//
//  LibraryViewModel.swift
//  Notes
//
//  Responsibility: Coordinates the Notebook → Section → Page navigation state, CRUD operations, reordering, paper-type settings, and automatic persistence via `PageStore`.
//  Inputs/Outputs: Observable state consumed by `LibraryRootView` and child views; persists every structural change through `PageStore` and on scene backgrounding.
//  Dependencies: Foundation, Observation, Domain, Persistence.
//  Errors: Any `PageStore` failure sets `activeErrorMessage` so the UI displays an alert rather than swallowing the error.
//  Tested in: NotesTests/Features/LibraryViewModelTests.swift
//

import Foundation
import Observation
import UIKit

@MainActor
@Observable
public final class LibraryViewModel {
    private let store: PageStore

    public private(set) var notebooks: [Notebook] = []
    public var selectedNotebookID: UUID? {
        didSet {
            if oldValue != selectedNotebookID {
                ensureValidSectionAndPageSelection()
            }
        }
    }
    public var selectedSectionID: UUID? {
        didSet {
            if oldValue != selectedSectionID {
                ensureValidPageSelection()
            }
        }
    }
    public var selectedPageID: UUID? {
        willSet {
            if selectedPageID != newValue {
                flushPendingDrawings()
                flushPendingNotebooks()
                selectedObjectID = nil
                isLassoModeActive = false
            }
        }
    }

    /// Currently selected `PageObject` ID on the active page (shows resize/move/rotate handles when non-nil).
    public var selectedObjectID: UUID?

    /// Whether the freehand Lasso selection tool is active in the editor.
    public var isLassoModeActive: Bool = false

    /// App-wide clipboard holding copied ink strokes and/or `PageObject`s across pages and notebooks.
    public var clipboardPayload: CanvasClipboardPayload?

    public var canPasteFromClipboard: Bool {
        guard let clipboardPayload else { return false }
        return !clipboardPayload.isEmpty
    }

    /// In-memory cache of loaded image asset data keyed by `assetID` for fast canvas and thumbnail rendering.
    private var assetCacheByID: [UUID: Data] = [:]

    /// In-memory cache of loaded Shape Library items keyed by `notebookID`.
    public private(set) var shapeLibraryItemsByNotebookID: [UUID: [ShapeLibraryItem]] = [:]

    /// In-memory cache of shape preview PNG images keyed by `itemID`.
    private var shapeLibraryPreviewCache: [UUID: Data] = [:]

    /// Non-nil when a save or load operation fails; bound to a user-visible alert.
    public var activeErrorMessage: String?

    /// When `true`, the page list only displays bookmarked pages for rapid navigation.
    public var isBookmarkFilterActive: Bool = false

    /// User preference for Scribble-to-Erase (persisted in UserDefaults, defaults to true).
    public var isScribbleToEraseEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isScribbleToEraseEnabled, forKey: Self.scribbleEnabledDefaultsKey)
        }
    }

    /// Current tool selection, widths, opacities, colours, ruler toggle, and finger/pencil input policy (persisted in UserDefaults).
    public var toolState: DrawingToolState {
        didSet {
            if let encoded = try? JSONEncoder().encode(toolState) {
                UserDefaults.standard.set(encoded, forKey: Self.toolStateDefaultsKey)
            }
        }
    }

    /// Three preset sizes per writing tool + rubber (Stage 2), edited in
    /// Settings, quick-selected in the tool popovers, persisted in
    /// UserDefaults.
    public var toolSizePresets: ToolSizePresets {
        didSet {
            toolSizePresets.save()
        }
    }

    /// Monotonically incremented each time a page's drawing data is saved so sidebar thumbnails refresh.
    public private(set) var drawingRevisionByPageID: [UUID: Int] = [:]

    private var pendingDrawingByPageID: [UUID: Data] = [:]
    private var debounceSaveTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingNotebooksSaveTask: Task<Void, Never>?
    private var pendingNotebooksRevisionPageIDs: Set<UUID> = []
    private var hasPendingNotebooksSave: Bool = false
    private let autosaveDebounceNanoseconds: UInt64

    public static let scribbleEnabledDefaultsKey = "Notes.isScribbleToEraseEnabled"
    public static let toolStateDefaultsKey = "Notes.drawingToolState"

    public init(
        store: PageStore,
        loadImmediately: Bool = true,
        autosaveDebounceNanoseconds: UInt64 = 400_000_000 // 400ms
    ) {
        self.store = store
        self.autosaveDebounceNanoseconds = autosaveDebounceNanoseconds
        if UserDefaults.standard.object(forKey: Self.scribbleEnabledDefaultsKey) == nil {
            self.isScribbleToEraseEnabled = true
        } else {
            self.isScribbleToEraseEnabled = UserDefaults.standard.bool(forKey: Self.scribbleEnabledDefaultsKey)
        }
        if let savedToolData = UserDefaults.standard.data(forKey: Self.toolStateDefaultsKey),
           let decodedToolState = try? JSONDecoder().decode(DrawingToolState.self, from: savedToolData) {
            self.toolState = decodedToolState
        } else {
            self.toolState = DrawingToolState()
        }
        self.toolSizePresets = ToolSizePresets.load()
        if loadImmediately {
            loadFromStore()
        }
    }

    // MARK: - Computed Active Items

    public var selectedNotebook: Notebook? {
        guard let selectedNotebookID else { return nil }
        return notebooks.first(where: { $0.id == selectedNotebookID })
    }

    public var selectedSection: NoteSection? {
        guard let notebook = selectedNotebook, let selectedSectionID else { return nil }
        return notebook.sections.first(where: { $0.id == selectedSectionID })
    }

    public var selectedPage: Page? {
        guard let section = selectedSection, let selectedPageID else { return nil }
        return section.pages.first(where: { $0.id == selectedPageID })
    }

    /// Returns the effective `PaperType` for any page in the currently selected notebook.
    public func effectivePaperType(for page: Page) -> PaperType {
        let defaultPaper = selectedNotebook?.defaultPaperType ?? .lined
        return page.effectivePaperType(notebookDefault: defaultPaper)
    }

    /// Index of the currently selected page within the active section (0-based), or `nil` if none.
    public var selectedPageIndex: Int? {
        guard let section = selectedSection, let selectedPageID else { return nil }
        return section.pages.firstIndex(where: { $0.id == selectedPageID })
    }

    public var canGoToPreviousPage: Bool {
        guard let index = selectedPageIndex else { return false }
        return index > 0
    }

    /// Selects the previous page in the current section if one exists.
    /// - Returns: `true` if navigation occurred, `false` if already on the first page.
    @discardableResult
    public func goToPreviousPage() -> Bool {
        guard let section = selectedSection,
              let index = selectedPageIndex,
              index > 0 else {
            return false
        }
        selectedPageID = section.pages[index - 1].id
        return true
    }

    /// Advances to the next page in the current section, or creates and selects a new page at the end if already on the last page.
    /// - Returns: The newly selected (or newly created) `Page`, or `nil` if no section is active.
    @discardableResult
    public func goToNextOrCreatePage() -> Page? {
        guard let notebook = selectedNotebook,
              let section = selectedSection else {
            return nil
        }
        if let index = selectedPageIndex, index + 1 < section.pages.count {
            let nextPage = section.pages[index + 1]
            selectedPageID = nextPage.id
            return nextPage
        } else {
            return createPage(
                in: section.id,
                notebookID: notebook.id,
                afterPageID: section.pages.last?.id
            )
        }
    }

    // MARK: - Persistence

    public func loadFromStore() {
        do {
            notebooks = try store.loadNotebooks()
            if selectedNotebookID == nil || !notebooks.contains(where: { $0.id == selectedNotebookID }) {
                selectedNotebookID = notebooks.first?.id
            }
            ensureValidSectionAndPageSelection()
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func saveNow() {
        flushPendingDrawings()
        pendingNotebooksSaveTask?.cancel()
        pendingNotebooksSaveTask = nil
        let dirtyPages = pendingNotebooksRevisionPageIDs
        pendingNotebooksRevisionPageIDs.removeAll()
        hasPendingNotebooksSave = false
        for pid in dirtyPages {
            drawingRevisionByPageID[pid, default: 0] += 1
        }
        do {
            try store.saveNotebooks(notebooks)
        } catch {
            hasPendingNotebooksSave = true
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Immediately writes any pending debounced notebook metadata edits (e.g. live text box typing) to `PageStore`.
    public func flushPendingNotebooks() {
        guard hasPendingNotebooksSave else { return }
        pendingNotebooksSaveTask?.cancel()
        pendingNotebooksSaveTask = nil
        let dirtyPages = pendingNotebooksRevisionPageIDs
        pendingNotebooksRevisionPageIDs.removeAll()
        hasPendingNotebooksSave = false
        for pid in dirtyPages {
            drawingRevisionByPageID[pid, default: 0] += 1
        }
        do {
            try store.saveNotebooks(notebooks)
        } catch {
            hasPendingNotebooksSave = true
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func scheduleNotebooksAutosave(for pageID: UUID) {
        hasPendingNotebooksSave = true
        pendingNotebooksRevisionPageIDs.insert(pageID)
        pendingNotebooksSaveTask?.cancel()

        let delay = autosaveDebounceNanoseconds
        pendingNotebooksSaveTask = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            self?.flushPendingNotebooks()
        }
    }

    // MARK: - Drawing Persistence & Debounced Autosave

    /// Loads the current drawing data for `pageID` (returning any unsaved in-memory buffer first, or loading from `store`).
    public func loadDrawingData(for pageID: UUID) -> Data? {
        if let pending = pendingDrawingByPageID[pageID] {
            return pending
        }
        do {
            return try store.loadDrawingData(for: pageID)
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// Schedules a debounced autosave after a stroke completes.
    public func scheduleDrawingAutosave(_ data: Data, for pageID: UUID) {
        pendingDrawingByPageID[pageID] = data
        debounceSaveTasks[pageID]?.cancel()

        let delay = autosaveDebounceNanoseconds
        debounceSaveTasks[pageID] = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            self?.commitPendingDrawing(for: pageID)
        }
    }

    /// Immediately writes any pending debounced drawing data to `PageStore` (called on page switch or app backgrounding).
    public func flushPendingDrawings() {
        for (_, task) in debounceSaveTasks {
            task.cancel()
        }
        debounceSaveTasks.removeAll()

        let pendingIDs = Array(pendingDrawingByPageID.keys)
        for pageID in pendingIDs {
            commitPendingDrawing(for: pageID)
        }
    }

    private func commitPendingDrawing(for pageID: UUID) {
        guard let data = pendingDrawingByPageID.removeValue(forKey: pageID) else { return }
        debounceSaveTasks.removeValue(forKey: pageID)
        do {
            try store.saveDrawingData(data, for: pageID)
            drawingRevisionByPageID[pageID, default: 0] += 1
            // Writing counts as editing for library Date Edited sorting.
            if let index = notebooks.firstIndex(where: { notebook in
                notebook.sections.contains { $0.pages.contains { $0.id == pageID } }
            }) {
                notebooks[index].updatedAt = Date()
                try? store.saveNotebooks(notebooks)
            }
        } catch {
            // Retain in pending dictionary so a page's strokes are never lost in memory if disk write fails
            pendingDrawingByPageID[pageID] = data
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func clearError() {
        activeErrorMessage = nil
    }

    // MARK: - Notebook Operations

    @discardableResult
    public func createNotebook(title: String? = nil, defaultPaperType: PaperType = .lined, coverStyle: NotebookCoverStyle? = nil) -> Notebook {
        let nextNumber = notebooks.count + 1
        let resolvedTitle = title ?? "Notebook \(nextNumber)"
        let now = Date()
        let firstPage = Page(title: "Page 1", paperTypeOverride: nil, createdAt: now, updatedAt: now)
        let firstSection = NoteSection(
            title: "Section 1",
            pages: [firstPage],
            createdAt: now,
            updatedAt: now
        )
        let notebook = Notebook(
            title: resolvedTitle,
            defaultPaperType: defaultPaperType,
            sections: [firstSection],
            createdAt: now,
            updatedAt: now,
            coverStyle: coverStyle
        )
        notebooks.append(notebook)
        selectedNotebookID = notebook.id
        selectedSectionID = firstSection.id
        selectedPageID = firstPage.id
        saveNow()
        return notebook
    }

    public func renameNotebook(id notebookID: UUID, to newTitle: String) {
        guard let index = notebooks.firstIndex(where: { $0.id == notebookID }) else { return }
        notebooks[index].rename(to: newTitle)
        saveNow()
    }

    public func setNotebookDefaultPaperType(id notebookID: UUID, to paperType: PaperType) {
        guard let index = notebooks.firstIndex(where: { $0.id == notebookID }) else { return }
        notebooks[index].setDefaultPaperType(paperType)
        saveNow()
    }

    public func setNotebookCoverStyle(id notebookID: UUID, to style: NotebookCoverStyle) {
        guard let index = notebooks.firstIndex(where: { $0.id == notebookID }) else { return }
        notebooks[index].setCoverStyle(style)
        saveNow()
    }

    /// Saves the user-drawn front-cover ink (`PKDrawing` data in the
    /// fixed cover coordinate space; nil clears it) and persists.
    public func setNotebookCoverDrawing(id notebookID: UUID, data: Data?) {
        guard let index = notebooks.firstIndex(where: { $0.id == notebookID }) else { return }
        notebooks[index].setCoverDrawingData(data)
        saveNow()
    }

    public func setNotebookFavourite(id notebookID: UUID, isFavourite: Bool) {
        guard let index = notebooks.firstIndex(where: { $0.id == notebookID }) else { return }
        notebooks[index].setFavourite(isFavourite)
        saveNow()
    }

    public func moveNotebooks(fromOffsets source: IndexSet, toOffset destination: Int) {
        notebooks.moveElements(fromOffsets: source, toOffset: destination)
        saveNow()
    }

    public func deleteNotebook(id notebookID: UUID) {
        guard let index = notebooks.firstIndex(where: { $0.id == notebookID }) else { return }
        let removed = notebooks.remove(at: index)
        let pageIDs = removed.sections.flatMap { $0.pages.map(\.id) }

        if selectedNotebookID == notebookID {
            selectedNotebookID = notebooks.first?.id
            ensureValidSectionAndPageSelection()
        }

        for pid in pageIDs {
            debounceSaveTasks[pid]?.cancel()
            debounceSaveTasks.removeValue(forKey: pid)
            pendingDrawingByPageID.removeValue(forKey: pid)
        }
        saveNow()
        do {
            try store.deleteDrawingData(for: pageIDs)
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - Section Operations

    @discardableResult
    public func createSection(in notebookID: UUID? = nil, title: String? = nil) -> NoteSection? {
        guard let targetNotebookID = notebookID ?? selectedNotebookID,
              let notebookIndex = notebooks.firstIndex(where: { $0.id == targetNotebookID }) else {
            return nil
        }
        let newSection = notebooks[notebookIndex].addSection(title: title)
        selectedNotebookID = targetNotebookID
        selectedSectionID = newSection.id
        selectedPageID = newSection.pages.first?.id
        saveNow()
        return newSection
    }

    public func renameSection(id sectionID: UUID, in notebookID: UUID? = nil, to newTitle: String) {
        guard let targetNotebookID = notebookID ?? selectedNotebookID,
              let notebookIndex = notebooks.firstIndex(where: { $0.id == targetNotebookID }),
              let sectionIndex = notebooks[notebookIndex].sections.firstIndex(where: { $0.id == sectionID }) else {
            return
        }
        notebooks[notebookIndex].sections[sectionIndex].rename(to: newTitle)
        notebooks[notebookIndex].updatedAt = Date()
        saveNow()
    }

    public func moveSections(in notebookID: UUID? = nil, fromOffsets source: IndexSet, toOffset destination: Int) {
        guard let targetNotebookID = notebookID ?? selectedNotebookID,
              let notebookIndex = notebooks.firstIndex(where: { $0.id == targetNotebookID }) else {
            return
        }
        notebooks[notebookIndex].moveSections(fromOffsets: source, toOffset: destination)
        saveNow()
    }

    public func deleteSection(id sectionID: UUID, in notebookID: UUID? = nil) {
        guard let targetNotebookID = notebookID ?? selectedNotebookID,
              let notebookIndex = notebooks.firstIndex(where: { $0.id == targetNotebookID }),
              let removed = notebooks[notebookIndex].deleteSection(id: sectionID) else {
            return
        }
        let pageIDs = removed.pages.map(\.id)

        if selectedSectionID == sectionID {
            ensureValidSectionAndPageSelection()
        }

        for pid in pageIDs {
            debounceSaveTasks[pid]?.cancel()
            debounceSaveTasks.removeValue(forKey: pid)
            pendingDrawingByPageID.removeValue(forKey: pid)
        }
        saveNow()
        do {
            try store.deleteDrawingData(for: pageIDs)
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - Page Operations

    /// Adds a new page immediately below the specified `afterPageID` (or below the currently selected page if omitted).
    /// Inherits the notebook's default paper type (`paperTypeOverride == nil`).
    @discardableResult
    public func createPage(
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil,
        afterPageID: UUID? = nil,
        title: String? = nil
    ) -> Page? {
        guard let targetNotebookID = notebookID ?? selectedNotebookID,
              let notebookIndex = notebooks.firstIndex(where: { $0.id == targetNotebookID }),
              let targetSectionID = sectionID ?? selectedSectionID,
              let sectionIndex = notebooks[notebookIndex].sections.firstIndex(where: { $0.id == targetSectionID }) else {
            return nil
        }

        let insertionAnchor = afterPageID ?? selectedPageID
        let newPage = notebooks[notebookIndex].sections[sectionIndex].addPage(
            title: title,
            afterPageID: insertionAnchor
        )
        notebooks[notebookIndex].updatedAt = Date()
        selectedNotebookID = targetNotebookID
        selectedSectionID = targetSectionID
        selectedPageID = newPage.id
        saveNow()
        return newPage
    }

    public func renamePage(
        id pageID: UUID,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil,
        to newTitle: String
    ) {
        guard let indices = pageIndices(pageID: pageID, sectionID: sectionID, notebookID: notebookID) else {
            return
        }
        let now = Date()
        notebooks[indices.notebook].sections[indices.section].pages[indices.page].rename(to: newTitle, now: now)
        notebooks[indices.notebook].sections[indices.section].updatedAt = now
        notebooks[indices.notebook].updatedAt = now
        saveNow()
    }

    /// Sets or clears a page's paper type override without touching any drawing data.
    public func setPagePaperTypeOverride(
        id pageID: UUID,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil,
        to overrideType: PaperType?
    ) {
        guard let indices = pageIndices(pageID: pageID, sectionID: sectionID, notebookID: notebookID) else {
            return
        }
        let now = Date()
        notebooks[indices.notebook].sections[indices.section].pages[indices.page].setPaperTypeOverride(overrideType, now: now)
        notebooks[indices.notebook].sections[indices.section].updatedAt = now
        notebooks[indices.notebook].updatedAt = now
        saveNow()
    }

    /// Toggles the bookmark status for a page and persists the change.
    public func toggleBookmark(
        id pageID: UUID,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) {
        guard let indices = pageIndices(pageID: pageID, sectionID: sectionID, notebookID: notebookID) else {
            return
        }
        let now = Date()
        notebooks[indices.notebook].sections[indices.section].pages[indices.page].toggleBookmark(now: now)
        notebooks[indices.notebook].sections[indices.section].updatedAt = now
        notebooks[indices.notebook].updatedAt = now
        saveNow()
    }

    /// Sets explicit bookmark status for a page.
    public func setPageBookmarked(
        id pageID: UUID,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil,
        to isBookmarked: Bool
    ) {
        guard let indices = pageIndices(pageID: pageID, sectionID: sectionID, notebookID: notebookID) else {
            return
        }
        let now = Date()
        notebooks[indices.notebook].sections[indices.section].pages[indices.page].setBookmarked(isBookmarked, now: now)
        notebooks[indices.notebook].sections[indices.section].updatedAt = now
        notebooks[indices.notebook].updatedAt = now
        saveNow()
    }

    public func movePages(
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil,
        fromOffsets source: IndexSet,
        toOffset destination: Int
    ) {
        guard let targetNotebookID = notebookID ?? selectedNotebookID,
              let notebookIndex = notebooks.firstIndex(where: { $0.id == targetNotebookID }),
              let targetSectionID = sectionID ?? selectedSectionID,
              let sectionIndex = notebooks[notebookIndex].sections.firstIndex(where: { $0.id == targetSectionID }) else {
            return
        }
        notebooks[notebookIndex].sections[sectionIndex].movePages(fromOffsets: source, toOffset: destination)
        notebooks[notebookIndex].updatedAt = Date()
        saveNow()
    }

    public func deletePage(id pageID: UUID, in sectionID: UUID? = nil, notebookID: UUID? = nil) {
        guard let targetNotebookID = notebookID ?? selectedNotebookID,
              let notebookIndex = notebooks.firstIndex(where: { $0.id == targetNotebookID }),
              let targetSectionID = sectionID ?? selectedSectionID,
              let sectionIndex = notebooks[notebookIndex].sections.firstIndex(where: { $0.id == targetSectionID }),
              notebooks[notebookIndex].sections[sectionIndex].deletePage(id: pageID) != nil else {
            return
        }
        notebooks[notebookIndex].updatedAt = Date()

        if selectedPageID == pageID {
            ensureValidPageSelection()
        }

        debounceSaveTasks[pageID]?.cancel()
        debounceSaveTasks.removeValue(forKey: pageID)
        pendingDrawingByPageID.removeValue(forKey: pageID)
        saveNow()
        do {
            try store.deleteDrawingData(for: [pageID])
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Deletes multiple pages by UUID from the specified section and cleans up their stored drawings.
    public func deletePages(
        ids pageIDs: Set<UUID>,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) {
        guard !pageIDs.isEmpty,
              let targetNotebookID = notebookID ?? selectedNotebookID,
              let notebookIndex = notebooks.firstIndex(where: { $0.id == targetNotebookID }),
              let targetSectionID = sectionID ?? selectedSectionID,
              let sectionIndex = notebooks[notebookIndex].sections.firstIndex(where: { $0.id == targetSectionID }) else {
            return
        }

        let removed = notebooks[notebookIndex].sections[sectionIndex].deletePages(ids: pageIDs)
        guard !removed.isEmpty else { return }

        let removedIDs = removed.map(\.id)
        for pid in removedIDs {
            debounceSaveTasks[pid]?.cancel()
            debounceSaveTasks.removeValue(forKey: pid)
            pendingDrawingByPageID.removeValue(forKey: pid)
        }
        notebooks[notebookIndex].updatedAt = Date()

        if let currentPageID = selectedPageID, pageIDs.contains(currentPageID) {
            ensureValidPageSelection()
        }

        saveNow()
        do {
            try store.deleteDrawingData(for: removedIDs)
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Moves a set of pages (preserving their relative order from the source section) to the end of `destinationSectionID`.
    public func movePages(
        ids pageIDs: Set<UUID>,
        fromSectionID sourceSectionID: UUID? = nil,
        toSectionID destinationSectionID: UUID,
        in notebookID: UUID? = nil
    ) {
        guard !pageIDs.isEmpty,
              let targetNotebookID = notebookID ?? selectedNotebookID,
              let notebookIndex = notebooks.firstIndex(where: { $0.id == targetNotebookID }),
              let resolvedSourceSectionID = sourceSectionID ?? selectedSectionID,
              resolvedSourceSectionID != destinationSectionID,
              let sourceIndex = notebooks[notebookIndex].sections.firstIndex(where: { $0.id == resolvedSourceSectionID }),
              let destIndex = notebooks[notebookIndex].sections.firstIndex(where: { $0.id == destinationSectionID }) else {
            return
        }

        let now = Date()
        let pagesToMove = notebooks[notebookIndex].sections[sourceIndex].pages.filter { pageIDs.contains($0.id) }
        guard !pagesToMove.isEmpty else { return }

        _ = notebooks[notebookIndex].sections[sourceIndex].deletePages(ids: pageIDs, now: now)
        notebooks[notebookIndex].sections[destIndex].pages.append(contentsOf: pagesToMove)
        notebooks[notebookIndex].sections[destIndex].updatedAt = now
        notebooks[notebookIndex].updatedAt = now

        selectedSectionID = destinationSectionID
        selectedPageID = pagesToMove.first?.id
        saveNow()
    }

    // MARK: - PageObject & Image Asset Operations (v1b)

    /// Loads binary asset data (e.g. PNG/JPEG image) for `assetID`, caching it in memory.
    public func loadAssetData(for assetID: UUID) -> Data? {
        if let cached = assetCacheByID[assetID] {
            return cached
        }
        do {
            if let loaded = try store.loadAssetData(for: assetID) {
                assetCacheByID[assetID] = loaded
                return loaded
            }
            return nil
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// Saves binary image asset data and inserts a new image `PageObject` onto the target page, selecting it immediately.
    @discardableResult
    public func insertImageObject(
        imageData: Data,
        intrinsicSize: CGSize,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) -> PageObject? {
        let assetID = UUID()
        do {
            try store.saveAssetData(imageData, for: assetID)
            assetCacheByID[assetID] = imageData
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }

        let object = PageObject.defaultImageObject(assetID: assetID, intrinsicSize: intrinsicSize)
        return addPageObject(object, on: pageID, in: sectionID, notebookID: notebookID)
    }

    /// Inserts a default-sized Basic Shape (`rectangle`, `circle`, `arrow`, `line`) onto the target page and selects it immediately.
    @discardableResult
    public func insertBasicShape(
        _ kind: BasicShapeKind,
        color: InkColorPreset? = nil,
        strokeWidth: CGFloat? = nil,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) -> PageObject? {
        let resolvedColor = color ?? toolState.penColor
        let resolvedWidth = strokeWidth ?? Swift.max(2.5, toolState.penWidth)
        let object = PageObject.defaultBasicShape(kind, color: resolvedColor, strokeWidth: resolvedWidth)
        return addPageObject(object, on: pageID, in: sectionID, notebookID: notebookID)
    }

    /// Inserts a default-sized structured grid Table onto the target page and selects it immediately.
    @discardableResult
    public func insertTable(
        rows: Int = 4,
        columns: Int = 3,
        color: InkColorPreset? = nil,
        hasHeaderRow: Bool = true,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) -> PageObject? {
        let resolvedColor = color ?? .black
        let object = PageObject.defaultTable(
            rows: rows,
            columns: columns,
            color: resolvedColor,
            hasHeaderRow: hasHeaderRow
        )
        return addPageObject(object, on: pageID, in: sectionID, notebookID: notebookID)
    }

    /// Inserts a Page-to-Page Link badge onto the target page and selects it immediately.
    @discardableResult
    public func insertPageLink(
        targetPageID: UUID,
        targetSectionID: UUID,
        targetNotebookID: UUID,
        title: String,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) -> PageObject? {
        let object = PageObject.defaultPageLink(
            targetPageID: targetPageID,
            targetSectionID: targetSectionID,
            targetNotebookID: targetNotebookID,
            title: title
        )
        return addPageObject(object, on: pageID, in: sectionID, notebookID: notebookID)
    }

    /// Inserts an inline-editable `.textBox` card onto the target page and selects it immediately.
    @discardableResult
    public func insertTextBox(
        text: String = "",
        style: TextBoxStyle? = nil,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) -> PageObject? {
        isLassoModeActive = false
        let resolvedStyle = style ?? TextBoxStyle()
        let object = PageObject.defaultTextBox(text: text, style: resolvedStyle)
        return addPageObject(object, on: pageID, in: sectionID, notebookID: notebookID)
    }

    /// Navigates directly to a target page in any notebook and section.
    public func navigateToPage(pageID: UUID, sectionID: UUID, notebookID: UUID) {
        selectedNotebookID = notebookID
        selectedSectionID = sectionID
        selectedPageID = pageID
        selectedObjectID = nil
        isLassoModeActive = false
    }

    /// Adds a `PageObject` to the specified page (defaulting to the currently selected page) and selects it.
    @discardableResult
    public func addPageObject(
        _ object: PageObject,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) -> PageObject? {
        guard let targetPageID = pageID ?? selectedPageID,
              let indices = pageIndices(pageID: targetPageID, sectionID: sectionID, notebookID: notebookID) else {
            return nil
        }
        let now = Date()
        notebooks[indices.notebook].sections[indices.section].pages[indices.page].addObject(object, now: now)
        let inserted = notebooks[indices.notebook].sections[indices.section].pages[indices.page].objects.last ?? object
        notebooks[indices.notebook].sections[indices.section].updatedAt = now
        notebooks[indices.notebook].updatedAt = now
        selectedObjectID = inserted.id
        drawingRevisionByPageID[targetPageID, default: 0] += 1
        saveNow()
        return inserted
    }

    /// Updates an existing `PageObject` (move, resize, rotate, recolour, text, styling) on the specified page.
    /// Pass `persistImmediately: false` during high-frequency live edits (typing/Scribble/dragging) to debounce disk writes.
    public func updatePageObject(
        _ updatedObject: PageObject,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil,
        persistImmediately: Bool = true
    ) {
        guard let targetPageID = pageID ?? selectedPageID,
              let indices = pageIndices(pageID: targetPageID, sectionID: sectionID, notebookID: notebookID) else {
            return
        }
        let now = Date()
        notebooks[indices.notebook].sections[indices.section].pages[indices.page].updateObject(updatedObject, now: now)
        notebooks[indices.notebook].sections[indices.section].updatedAt = now
        notebooks[indices.notebook].updatedAt = now
        if persistImmediately {
            pendingNotebooksRevisionPageIDs.remove(targetPageID)
            drawingRevisionByPageID[targetPageID, default: 0] += 1
            saveNow()
        } else {
            scheduleNotebooksAutosave(for: targetPageID)
        }
    }

    /// Replaces the entire `[PageObject]` array on a page (used by Undo/Redo).
    public func setPageObjects(
        _ objects: [PageObject],
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) {
        guard let targetPageID = pageID ?? selectedPageID,
              let indices = pageIndices(pageID: targetPageID, sectionID: sectionID, notebookID: notebookID) else {
            return
        }
        let now = Date()
        notebooks[indices.notebook].sections[indices.section].pages[indices.page].setObjects(objects, now: now)
        notebooks[indices.notebook].sections[indices.section].updatedAt = now
        notebooks[indices.notebook].updatedAt = now
        if let selectedObjectID, !objects.contains(where: { $0.id == selectedObjectID }) {
            self.selectedObjectID = nil
        }
        drawingRevisionByPageID[targetPageID, default: 0] += 1
        saveNow()
    }

    /// Duplicates an existing `PageObject` on the page with a slight `(18, 18)` offset and selects the duplicate.
    @discardableResult
    public func duplicatePageObject(
        id objectID: UUID,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) -> PageObject? {
        guard let targetPageID = pageID ?? selectedPageID,
              let indices = pageIndices(pageID: targetPageID, sectionID: sectionID, notebookID: notebookID),
              let original = notebooks[indices.notebook].sections[indices.section].pages[indices.page].objects.first(where: { $0.id == objectID }) else {
            return nil
        }
        let duplicate = PageObject(
            id: UUID(),
            frame: original.frame.offsetBy(dx: 18, dy: 18),
            rotation: original.rotation,
            zIndex: original.zIndex + 1,
            kind: original.kind
        )
        return addPageObject(duplicate, on: targetPageID, in: sectionID, notebookID: notebookID)
    }

    /// Deletes a `PageObject` by ID from the specified page.
    public func deletePageObject(
        id objectID: UUID,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) {
        guard let targetPageID = pageID ?? selectedPageID,
              let indices = pageIndices(pageID: targetPageID, sectionID: sectionID, notebookID: notebookID),
              notebooks[indices.notebook].sections[indices.section].pages[indices.page].deleteObject(id: objectID) != nil else {
            return
        }
        let now = Date()
        notebooks[indices.notebook].sections[indices.section].updatedAt = now
        notebooks[indices.notebook].updatedAt = now
        if selectedObjectID == objectID {
            selectedObjectID = nil
        }
        drawingRevisionByPageID[targetPageID, default: 0] += 1
        saveNow()
    }

    // MARK: - Lasso Copy & Paste Across Pages and Notebooks (v1b Increment 2)

    /// Copies a single `PageObject` (and its underlying image asset bytes if `.image`) to the app-wide clipboard.
    public func copySingleObjectToClipboard(
        id objectID: UUID,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) {
        copyObjectsAndStrokesToClipboard(
            strokeDrawingData: nil,
            strokeBounds: nil,
            objectIDs: [objectID],
            on: pageID,
            in: sectionID,
            notebookID: notebookID
        )
    }

    /// Copies selected ink strokes (`strokeDrawingData` + `strokeBounds`) and/or `PageObject`s into `clipboardPayload`.
    public func copyObjectsAndStrokesToClipboard(
        strokeDrawingData: Data?,
        strokeBounds: CGRect?,
        objectIDs: Set<UUID>,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) {
        var copiedObjects: [PageObject] = []
        var copiedAssets: [UUID: Data] = [:]

        if let targetPageID = pageID ?? selectedPageID,
           let indices = pageIndices(pageID: targetPageID, sectionID: sectionID, notebookID: notebookID) {
            let pageObjects = notebooks[indices.notebook].sections[indices.section].pages[indices.page].objects
            copiedObjects = pageObjects.filter { objectIDs.contains($0.id) }
            for obj in copiedObjects {
                if case .image(let assetID) = obj.kind, let data = loadAssetData(for: assetID) {
                    copiedAssets[assetID] = data
                }
            }
        }

        let payload = CanvasClipboardPayload(
            strokeDrawingData: strokeDrawingData,
            strokeBounds: strokeBounds,
            objects: copiedObjects,
            imageAssetsByID: copiedAssets
        )
        guard !payload.isEmpty else { return }
        clipboardPayload = payload
    }

    /// Pastes the contents of `clipboardPayload` onto the specified page as selectable, resizable, rotatable `PageObject`s.
    @discardableResult
    public func pasteFromClipboard(
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) -> [PageObject] {
        guard let payload = clipboardPayload,
              !payload.isEmpty,
              let targetPageID = pageID ?? selectedPageID,
              let indices = pageIndices(pageID: targetPageID, sectionID: sectionID, notebookID: notebookID) else {
            return []
        }

        var pastedObjects: [PageObject] = []
        let isLassoActiveBeforePaste = isLassoModeActive
        isLassoModeActive = false

        // 1. If the clipboard contains copied ink strokes, place them as a .strokeGroup PageObject
        if let strokeData = payload.strokeDrawingData, !strokeData.isEmpty {
            let rawBounds = payload.strokeBounds ?? CGRect(x: 160, y: 240, width: 180, height: 120)
            let safeW = Swift.max(PageObject.minimumDimension, rawBounds.width)
            let safeH = Swift.max(PageObject.minimumDimension, rawBounds.height)
            let maxX = Swift.max(16, PageGeometry.a4Width - safeW - 16)
            let maxY = Swift.max(16, PageGeometry.a4Height - safeH - 16)
            let offsetFrame = CGRect(
                x: Swift.max(16, Swift.min(rawBounds.minX + 18, maxX)),
                y: Swift.max(16, Swift.min(rawBounds.minY + 18, maxY)),
                width: safeW,
                height: safeH
            )
            let strokeObject = PageObject(
                frame: offsetFrame,
                rotation: 0,
                kind: .strokeGroup(
                    drawingData: strokeData,
                    sourceBoundsWidth: safeW,
                    sourceBoundsHeight: safeH,
                    tintColorOverride: nil
                )
            )
            if let inserted = addPageObject(strokeObject, on: targetPageID, in: sectionID, notebookID: notebookID) {
                pastedObjects.append(inserted)
            }
        }

        // 2. If the clipboard contains copied PageObjects, clone each one (duplicating image asset bytes under a fresh UUID)
        for copiedObj in payload.objects {
            var newKind = copiedObj.kind
            if case .image(let oldAssetID) = copiedObj.kind,
               let assetBytes = payload.imageAssetsByID[oldAssetID] ?? loadAssetData(for: oldAssetID) {
                let newAssetID = UUID()
                try? store.saveAssetData(assetBytes, for: newAssetID)
                assetCacheByID[newAssetID] = assetBytes
                newKind = .image(assetID: newAssetID)
            }

            let maxX = Swift.max(16, PageGeometry.a4Width - copiedObj.width - 16)
            let maxY = Swift.max(16, PageGeometry.a4Height - copiedObj.height - 16)
            let targetX = Swift.max(16, Swift.min(copiedObj.x + 18, maxX))
            let targetY = Swift.max(16, Swift.min(copiedObj.y + 18, maxY))
            let maxExistingZIndex = notebooks[indices.notebook].sections[indices.section].pages[indices.page].objects.map(\.zIndex).max() ?? 0
            let cloned = PageObject(
                id: UUID(),
                frame: CGRect(x: targetX, y: targetY, width: copiedObj.width, height: copiedObj.height),
                rotation: copiedObj.rotation,
                zIndex: maxExistingZIndex + 1,
                kind: newKind
            )
            if let inserted = addPageObject(cloned, on: targetPageID, in: sectionID, notebookID: notebookID) {
                pastedObjects.append(inserted)
            }
        }

        if pastedObjects.isEmpty && isLassoActiveBeforePaste {
            isLassoModeActive = true
        }
        return pastedObjects
    }

    // MARK: - Shape Library Operations (v1b Increment 3)

    /// Loads all saved ShapeLibraryItem models for the given notebook, caching them in memory.
    public func loadShapeLibraryItems(for notebookID: UUID) -> [ShapeLibraryItem] {
        if let cached = shapeLibraryItemsByNotebookID[notebookID] {
            return cached
        }
        do {
            let loaded = try store.loadShapeLibraryItems(for: notebookID)
            shapeLibraryItemsByNotebookID[notebookID] = loaded
            return loaded
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    /// Loads the transparent PNG preview image data for a ShapeLibraryItem, caching it in memory.
    public func loadShapeLibraryPreview(for itemID: UUID) -> Data? {
        if let cached = shapeLibraryPreviewCache[itemID] {
            return cached
        }
        do {
            if let loaded = try store.loadShapeLibraryPreview(for: itemID) {
                shapeLibraryPreviewCache[itemID] = loaded
                return loaded
            }
            return nil
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// Saves lassoed ink strokes to a notebook's Shape Library with a custom label and transparent preview PNG.
    @discardableResult
    public func saveToShapeLibrary(
        label: String,
        strokeDrawingData: Data,
        sourceBounds: CGRect,
        previewPNGData: Data,
        notebookID: UUID? = nil
    ) -> ShapeLibraryItem? {
        guard let targetNotebookID = notebookID ?? selectedNotebookID else { return nil }

        let item = ShapeLibraryItem(
            notebookID: targetNotebookID,
            label: label,
            strokeDrawingData: strokeDrawingData,
            sourceBoundsWidth: sourceBounds.width,
            sourceBoundsHeight: sourceBounds.height
        )

        do {
            try store.saveShapeLibraryItem(item, previewPNGData: previewPNGData)
            shapeLibraryPreviewCache[item.id] = previewPNGData
            var currentItems = shapeLibraryItemsByNotebookID[targetNotebookID] ?? (try? store.loadShapeLibraryItems(for: targetNotebookID)) ?? []
            if let idx = currentItems.firstIndex(where: { $0.id == item.id }) {
                currentItems[idx] = item
            } else {
                currentItems.insert(item, at: 0)
            }
            shapeLibraryItemsByNotebookID[targetNotebookID] = currentItems
            return item
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// Deletes an item and its preview from the notebook's Shape Library.
    public func deleteShapeLibraryItem(id itemID: UUID, notebookID: UUID) {
        do {
            try store.deleteShapeLibraryItem(id: itemID, notebookID: notebookID)
            shapeLibraryPreviewCache.removeValue(forKey: itemID)
            if var currentItems = shapeLibraryItemsByNotebookID[notebookID] {
                currentItems.removeAll { $0.id == itemID }
                shapeLibraryItemsByNotebookID[notebookID] = currentItems
            }
        } catch {
            activeErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Places a shape from the Shape Library onto the page as an interactive, resizable, rotatable `.strokeGroup` `PageObject`.
    @discardableResult
    public func placeShapeLibraryItem(
        _ item: ShapeLibraryItem,
        on pageID: UUID? = nil,
        in sectionID: UUID? = nil,
        notebookID: UUID? = nil
    ) -> PageObject? {
        let safeW = Swift.max(PageObject.minimumDimension, item.sourceBoundsWidth)
        let safeH = Swift.max(PageObject.minimumDimension, item.sourceBoundsHeight)
        let origin = CGPoint(
            x: (PageGeometry.a4Width - safeW) * 0.5,
            y: (PageGeometry.a4Height - safeH) * 0.38
        )
        let object = PageObject(
            frame: CGRect(origin: origin, size: CGSize(width: safeW, height: safeH)),
            rotation: 0,
            kind: .strokeGroup(
                drawingData: item.strokeDrawingData,
                sourceBoundsWidth: safeW,
                sourceBoundsHeight: safeH,
                tintColorOverride: nil
            )
        )
        return addPageObject(object, on: pageID, in: sectionID, notebookID: notebookID)
    }

    // MARK: - Selection Helpers

    private func ensureValidSectionAndPageSelection() {
        guard let notebook = selectedNotebook else {
            selectedSectionID = nil
            selectedPageID = nil
            return
        }
        if let currentSectionID = selectedSectionID,
           notebook.sections.contains(where: { $0.id == currentSectionID }) {
            ensureValidPageSelection()
        } else {
            selectedSectionID = notebook.sections.first?.id
            ensureValidPageSelection()
        }
    }

    private func ensureValidPageSelection() {
        guard let section = selectedSection else {
            selectedPageID = nil
            return
        }
        if let currentPageID = selectedPageID,
           section.pages.contains(where: { $0.id == currentPageID }) {
            return
        }
        selectedPageID = section.pages.first?.id
    }

    private func pageIndices(
        pageID: UUID,
        sectionID: UUID?,
        notebookID: UUID?
    ) -> (notebook: Int, section: Int, page: Int)? {
        guard let targetNotebookID = notebookID ?? selectedNotebookID,
              let notebookIndex = notebooks.firstIndex(where: { $0.id == targetNotebookID }),
              let targetSectionID = sectionID ?? selectedSectionID,
              let sectionIndex = notebooks[notebookIndex].sections.firstIndex(where: { $0.id == targetSectionID }),
              let pageIndex = notebooks[notebookIndex].sections[sectionIndex].pages.firstIndex(where: { $0.id == pageID }) else {
            return nil
        }
        return (notebookIndex, sectionIndex, pageIndex)
    }
}
