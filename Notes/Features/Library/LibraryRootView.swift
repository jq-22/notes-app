//
//  LibraryRootView.swift
//  Notes
//
//  Responsibility: Stage 1 redesign shell. Lands on LibraryHomeView
//  (sidebar + notebook covers); opening a notebook shows the flat
//  monochrome sections/pages column (custom header, plain lists,
//  ink-filled selected rows) and editor detail. Rename/delete dialogs and
//  PDF sharing live here and are shared by both surfaces.
//  Also observes scenePhase to flush any pending state when the app backgrounds, and presents save/load errors via alert.
//  Dependencies: SwiftUI, UIKit, Domain, DesignSystem, LibraryViewModel, PageThumbnailView, PageEditorView, PagePDFExporter.
//

import SwiftUI
import UIKit

public struct LibraryRootView: View {
    @Bindable var viewModel: LibraryViewModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var columnVisibility: NavigationSplitViewVisibility = .doubleColumn
    @AppStorage(AppearancePreference.defaultsKey)
    private var appearanceRaw: String = AppearancePreference.system.rawValue

    /// Stage 1 redesign: the app lands on the library home; opening a
    /// notebook swaps to the existing sections/pages/editor flow.
    @State private var isNotebookOpen: Bool = false

    // Rename dialog state
    @State private var renameTarget: RenameTarget?
    @State private var renameDraftTitle: String = ""

    // Delete confirmation state
    @State private var deleteTarget: DeleteTarget?

    // Multi-page selection mode state
    @State private var isSelectingPages: Bool = false
    @State private var selectedPageIDsForBatch: Set<UUID> = []

    // Share PDF sheet state
    @State private var sharedPDFItem: SharedPDFItem?

    // Cover editor sheet + sidebar reorder mode
    @State private var isCoverEditorPresented: Bool = false
    @State private var sidebarEditMode: EditMode = .inactive

    public init(viewModel: LibraryViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        Group {
            if isNotebookOpen {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sectionAndPageColumn
                } detail: {
                    detailColumn
                }
            } else {
                LibraryHomeView(
                    viewModel: viewModel,
                    onOpenNotebook: { notebookID in
                        viewModel.selectedNotebookID = notebookID
                        withAnimation(.easeInOut(duration: 0.25)) {
                            isNotebookOpen = true
                        }
                    },
                    onRenameNotebook: { notebook in
                        beginRename(.notebook(id: notebook.id, currentTitle: notebook.title))
                    },
                    onDeleteNotebook: { notebook in
                        deleteTarget = .notebook(id: notebook.id, title: notebook.title)
                    }
                )
            }
        }
        .tint(Theme.Ink.primary)
        .preferredColorScheme(
            (AppearancePreference(rawValue: appearanceRaw) ?? .system).colorScheme
        )
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background || newPhase == .inactive {
                viewModel.saveNow()
            }
        }
        .onChange(of: viewModel.selectedSectionID) { _, _ in
            isSelectingPages = false
            selectedPageIDsForBatch.removeAll()
        }
        .sheet(item: $sharedPDFItem) { item in
            ActivityShareSheet(activityItems: [item.url])
                .presentationDetents([.medium, .large])
        }
        .alert(
            "Rename \(renameTarget?.kindLabel ?? "Item")",
            isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            ),
            presenting: renameTarget
        ) { target in
            TextField("Title", text: $renameDraftTitle)
            Button("Save") {
                commitRename(target: target, newTitle: renameDraftTitle)
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) {
                renameTarget = nil
            }
        }
        .confirmationDialog(
            deleteTarget?.confirmationTitle ?? "Delete?",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            titleVisibility: .visible,
            presenting: deleteTarget
        ) { target in
            Button("Delete \"\(target.title)\"", role: .destructive) {
                commitDelete(target: target)
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) {
                deleteTarget = nil
            }
        } message: { target in
            Text(target.confirmationMessage)
        }
        .alert(
            "Storage Error",
            isPresented: Binding(
                get: { viewModel.activeErrorMessage != nil },
                set: { if !$0 { viewModel.clearError() } }
            )
        ) {
            Button("OK", role: .cancel) {
                viewModel.clearError()
            }
        } message: {
            Text(viewModel.activeErrorMessage ?? "")
        }
    }

    // MARK: - Sections and Pages (opened notebook)

    @ViewBuilder
    private var sectionAndPageColumn: some View {
        if let notebook = viewModel.selectedNotebook {
            VStack(spacing: 0) {
                sidebarHeader(for: notebook)
                Divider().overlay(Theme.Ink.hairline)
                sectionsList(for: notebook)
                Divider().overlay(Theme.Ink.hairline)
                pagesList(for: notebook)
            }
            .background(Theme.Ink.paper)
            .tint(Theme.Ink.primary)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $isCoverEditorPresented) {
                CoverEditorSheet(viewModel: viewModel, notebook: notebook)
            }
        } else {
            emptyState(systemImage: "book.closed", title: "Select a Notebook") {
                EmptyView()
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func sidebarHeader(for notebook: Notebook) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        isNotebookOpen = false
                    }
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Library")
                            .font(.system(size: 13))
                    }
                    .foregroundStyle(Theme.Ink.secondary)
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to Library")

                Spacer(minLength: 4)

                Button(sidebarEditMode.isEditing ? "Done" : "Edit") {
                    withAnimation {
                        sidebarEditMode = sidebarEditMode.isEditing ? .inactive : .active
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.Ink.primary)
                .buttonStyle(.plain)
                .frame(height: 32)
                .padding(.horizontal, 4)
                .disabled(isSelectingPages)
                .opacity(isSelectingPages ? 0.3 : 1)
                .accessibilityLabel(sidebarEditMode.isEditing ? "Done reordering" : "Reorder sections and pages")

                sidebarIconButton(systemName: "book.closed", help: "Edit cover") {
                    isCoverEditorPresented = true
                }

                Menu {
                    Picker(
                        "Default Paper",
                        selection: Binding<PaperType>(
                            get: { notebook.defaultPaperType },
                            set: { viewModel.setNotebookDefaultPaperType(id: notebook.id, to: $0) }
                        )
                    ) {
                        ForEach(PaperType.allCases) { paper in
                            Label(paper.displayName, systemImage: paper.systemImageName)
                                .tag(paper)
                        }
                    }
                } label: {
                    Image(systemName: notebook.defaultPaperType.systemImageName)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.Ink.primary)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .help("Default paper type for new pages in this notebook")
                .accessibilityLabel("Default paper")

                sidebarIconButton(
                    systemName: viewModel.isBookmarkFilterActive ? "bookmark.fill" : "bookmark",
                    help: viewModel.isBookmarkFilterActive ? "Show all pages" : "Show only bookmarked pages",
                    isSelected: viewModel.isBookmarkFilterActive
                ) {
                    viewModel.isBookmarkFilterActive.toggle()
                }

                sidebarIconButton(
                    systemName: "sidebar.left",
                    help: columnVisibility == .detailOnly ? "Show sidebar" : "Hide sidebar"
                ) {
                    withAnimation {
                        columnVisibility = (columnVisibility == .detailOnly) ? .doubleColumn : .detailOnly
                    }
                }
            }

            Text(notebook.title)
                .font(.system(.headline, design: .default).weight(.semibold))
                .foregroundStyle(Theme.Ink.primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, Theme.Spacing.medium)
        .padding(.top, Theme.Spacing.small)
        .padding(.bottom, 10)
    }

    /// Flat monochrome icon button; selected = filled ink circle.
    private func sidebarIconButton(
        systemName: String,
        help: String,
        isSelected: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isSelected ? Theme.Ink.onFilled : Theme.Ink.primary)
                .frame(width: 32, height: 32)
                .background(isSelected ? Theme.Ink.filled : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Bare "+" for a list header.
    private func addButton(help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.Ink.primary)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func listHeaderTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.Ink.secondary)
            .textCase(.uppercase)
    }

    /// Minimal monochrome empty state: icon, title, optional action.
    private func emptyState<Actions: View>(
        systemImage: String,
        title: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(spacing: Theme.Spacing.medium) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.Ink.secondary)
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.Ink.secondary)
            actions()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Ink.paper)
    }

    private func emptyStateAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.Ink.onFilled)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Theme.Ink.filled, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func sectionsList(for notebook: Notebook) -> some View {
        List(selection: $viewModel.selectedSectionID) {
            Section {
                ForEach(notebook.sections) { section in
                    let isSelected = viewModel.selectedSectionID == section.id
                    HStack(spacing: 10) {
                        Image(systemName: "folder")
                            .font(.system(size: 15, weight: .medium))
                        Text(section.title)
                            .font(Theme.Fonts.rowTitle)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(isSelected ? Theme.Ink.onFilled : Theme.Ink.primary)
                    .tag(section.id)
                    .listRowBackground(isSelected ? Theme.Ink.filled : Theme.Ink.paper)
                    .listRowSeparatorTint(Theme.Ink.hairline)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .contextMenu {
                        Button {
                            beginRename(.section(notebookID: notebook.id, sectionID: section.id, currentTitle: section.title))
                        } label: {
                            Label("Rename Section", systemImage: "pencil")
                        }
                        Divider()
                        Button(role: .destructive) {
                            deleteTarget = .section(notebookID: notebook.id, sectionID: section.id, title: section.title)
                        } label: {
                            Label("Delete Section", systemImage: "trash")
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            deleteTarget = .section(notebookID: notebook.id, sectionID: section.id, title: section.title)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .tint(Theme.Ink.filled)
                        Button {
                            beginRename(.section(notebookID: notebook.id, sectionID: section.id, currentTitle: section.title))
                        } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        .tint(Theme.Ink.primary)
                    }
                }
                .onMove { source, destination in
                    viewModel.moveSections(in: notebook.id, fromOffsets: source, toOffset: destination)
                }
            } header: {
                HStack(spacing: 4) {
                    listHeaderTitle("Sections")
                    Spacer()
                    addButton(help: "Add section") {
                        viewModel.createSection(in: notebook.id)
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 12))
                .listRowBackground(Theme.Ink.paper)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.Ink.paper)
        .environment(\.editMode, $sidebarEditMode)
        .frame(minHeight: 160, maxHeight: 260)
    }

    @ViewBuilder
    private func pagesList(for notebook: Notebook) -> some View {
        if let section = viewModel.selectedSection {
            let displayedPages = viewModel.isBookmarkFilterActive
                ? section.pages.filter(\.isBookmarked)
                : section.pages

            if viewModel.isBookmarkFilterActive && displayedPages.isEmpty {
                emptyState(systemImage: "bookmark", title: "No Bookmarked Pages") {
                    EmptyView()
                }
            } else {
                VStack(spacing: 0) {
                    List(
                        selection: isSelectingPages
                            ? $selectedPageIDsForBatch
                            : Binding<Set<UUID>>(
                                get: { viewModel.selectedPageID.map { [$0] } ?? [] },
                                set: { newSet in
                                    // While reordering, taps only
                                    // move rows; selection stays put.
                                    guard !sidebarEditMode.isEditing else { return }
                                    if let first = newSet.first {
                                        viewModel.selectedPageID = first
                                    }
                                }
                            )
                    ) {
                        Section {
                            ForEach(Array(displayedPages.enumerated()), id: \.element.id) { index, page in
                                let effectivePaper = page.effectivePaperType(notebookDefault: notebook.defaultPaperType)
                                let _ = viewModel.drawingRevisionByPageID[page.id]
                                let isSelectedRow = isSelectingPages
                                    ? selectedPageIDsForBatch.contains(page.id)
                                    : (viewModel.selectedPageID == page.id)
                                HStack(spacing: Theme.Spacing.medium) {
                                    PageThumbnailView(
                                        paperType: effectivePaper,
                                        drawingData: viewModel.loadDrawingData(for: page.id),
                                        pageObjects: page.objects,
                                        assetDataProvider: { viewModel.loadAssetData(for: $0) },
                                        pageNumber: index + 1,
                                        isBookmarked: page.isBookmarked,
                                        isSelected: isSelectingPages
                                            ? selectedPageIDsForBatch.contains(page.id)
                                            : (viewModel.selectedPageID == page.id)
                                    )
                                    HStack(spacing: 4) {
                                        Text(page.title)
                                            .font(Theme.Fonts.rowTitle)
                                            .lineLimit(1)
                                        if page.isBookmarked {
                                            Image(systemName: "bookmark.fill")
                                                .font(.caption2)
                                        }
                                    }
                                    .foregroundStyle(isSelectedRow ? Theme.Ink.onFilled : Theme.Ink.primary)
                                }
                                .padding(.vertical, 2)
                                .tag(page.id)
                                .listRowBackground(isSelectedRow ? Theme.Ink.filled : Theme.Ink.paper)
                                .listRowSeparatorTint(Theme.Ink.hairline)
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                                .contextMenu {
                                    Button {
                                        viewModel.toggleBookmark(id: page.id, in: section.id, notebookID: notebook.id)
                                    } label: {
                                        Label(page.isBookmarked ? "Remove Bookmark" : "Bookmark Page", systemImage: page.isBookmarked ? "bookmark.slash" : "bookmark")
                                    }

                                    Divider()

                                    Button {
                                        viewModel.createPage(
                                            in: section.id,
                                            notebookID: notebook.id,
                                            afterPageID: page.id
                                        )
                                    } label: {
                                        Label("Add Page Below", systemImage: "doc.badge.plus")
                                    }

                                Button {
                                    beginRename(.page(notebookID: notebook.id, sectionID: section.id, pageID: page.id, currentTitle: page.title))
                                } label: {
                                    Label("Rename Page", systemImage: "pencil")
                                }

                                Menu {
                                    Button {
                                        viewModel.setPagePaperTypeOverride(
                                            id: page.id,
                                            in: section.id,
                                            notebookID: notebook.id,
                                            to: nil
                                        )
                                    } label: {
                                        if page.paperTypeOverride == nil {
                                            Label("Notebook Default (\(notebook.defaultPaperType.displayName))", systemImage: "checkmark")
                                        } else {
                                            Text("Notebook Default (\(notebook.defaultPaperType.displayName))")
                                        }
                                    }
                                    Divider()
                                    ForEach(PaperType.allCases) { paper in
                                        Button {
                                            viewModel.setPagePaperTypeOverride(
                                                id: page.id,
                                                in: section.id,
                                                notebookID: notebook.id,
                                                to: paper
                                            )
                                        } label: {
                                            if page.paperTypeOverride == paper {
                                                Label(paper.displayName, systemImage: "checkmark")
                                            } else {
                                                Label(paper.displayName, systemImage: paper.systemImageName)
                                            }
                                        }
                                    }
                                } label: {
                                    Label("Paper Style", systemImage: effectivePaper.systemImageName)
                                }

                                Button {
                                    sharePagesAsPDF(pages: [page], in: notebook, fileNameTitle: page.title)
                                } label: {
                                    Label("Share Page (PDF)", systemImage: "square.and.arrow.up")
                                }

                                Button {
                                    isSelectingPages = true
                                    selectedPageIDsForBatch = [page.id]
                                } label: {
                                    Label("Select Pages", systemImage: "checkmark.circle")
                                }

                                if notebook.sections.count > 1 {
                                    Menu {
                                        ForEach(notebook.sections.filter { $0.id != section.id }) { targetSection in
                                            Button {
                                                viewModel.movePages(
                                                    ids: [page.id],
                                                    fromSectionID: section.id,
                                                    toSectionID: targetSection.id,
                                                    in: notebook.id
                                                )
                                            } label: {
                                                Label(targetSection.title, systemImage: "folder")
                                            }
                                        }
                                    } label: {
                                        Label("Move to Section", systemImage: "folder.badge.gearshape")
                                    }
                                }

                                Divider()

                                Button(role: .destructive) {
                                    deleteTarget = .page(
                                        notebookID: notebook.id,
                                        sectionID: section.id,
                                        pageID: page.id,
                                        title: page.title
                                    )
                                } label: {
                                    Label("Delete Page", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    viewModel.toggleBookmark(id: page.id, in: section.id, notebookID: notebook.id)
                                } label: {
                                    Label(page.isBookmarked ? "Unbookmark" : "Bookmark", systemImage: page.isBookmarked ? "bookmark.slash" : "bookmark.fill")
                                }
                                .tint(Theme.Ink.primary)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    deleteTarget = .page(
                                        notebookID: notebook.id,
                                        sectionID: section.id,
                                        pageID: page.id,
                                        title: page.title
                                    )
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .tint(Theme.Ink.filled)
                                Button {
                                    beginRename(.page(notebookID: notebook.id, sectionID: section.id, pageID: page.id, currentTitle: page.title))
                                } label: {
                                    Label("Rename", systemImage: "pencil")
                                }
                                .tint(Theme.Ink.primary)
                            }
                        }
                        .onMove { source, destination in
                            viewModel.movePages(
                                in: section.id,
                                notebookID: notebook.id,
                                fromOffsets: source,
                                toOffset: destination
                            )
                        }
                    } header: {
                        HStack(spacing: 4) {
                            listHeaderTitle(viewModel.isBookmarkFilterActive ? "Bookmarked" : "Pages")
                            Spacer()
                            if !displayedPages.isEmpty {
                                Button(isSelectingPages ? "Done" : "Select") {
                                    isSelectingPages.toggle()
                                    if !isSelectingPages {
                                        selectedPageIDsForBatch.removeAll()
                                    }
                                }
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.Ink.primary)
                                .buttonStyle(.plain)
                                .frame(height: 28)
                                .padding(.horizontal, 4)
                                .disabled(sidebarEditMode.isEditing)
                                .opacity(sidebarEditMode.isEditing ? 0.3 : 1)
                            }
                            addButton(help: "Add page") {
                                viewModel.createPage(
                                    in: section.id,
                                    notebookID: notebook.id,
                                    afterPageID: viewModel.selectedPageID
                                )
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 12))
                        .listRowBackground(Theme.Ink.paper)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Theme.Ink.paper)
                .environment(\.editMode, Binding<EditMode>(
                    get: { (isSelectingPages || sidebarEditMode.isEditing) ? .active : .inactive },
                    set: { newValue in
                        if !isSelectingPages {
                            sidebarEditMode = newValue
                        }
                    }
                ))
                .overlay {
                    if section.pages.isEmpty {
                        emptyState(systemImage: "doc", title: "No Pages") {
                            emptyStateAction("New Page") {
                                viewModel.createPage(in: section.id, notebookID: notebook.id)
                            }
                        }
                    }
                }
            }

                if isSelectingPages {
                    Divider().overlay(Theme.Ink.hairline)
                    multiSelectActionBar(for: notebook, section: section)
                }
            }
        } else {
            emptyState(systemImage: "folder", title: "No Section Selected") {
                emptyStateAction("New Section") {
                    viewModel.createSection(in: notebook.id)
                }
            }
        }
    }

    // MARK: - Multi-Select Bar & PDF Share

    private func multiSelectActionBar(for notebook: Notebook, section: NoteSection) -> some View {
        let selectedOrderedPages = section.pages.filter { selectedPageIDsForBatch.contains($0.id) }
        let count = selectedOrderedPages.count
        let otherSections = notebook.sections.filter { $0.id != section.id }

        return HStack(spacing: Theme.Spacing.large) {
            Spacer()

            Button {
                let title = count == 1
                    ? (selectedOrderedPages.first?.title ?? section.title)
                    : "\(notebook.title) - \(section.title) (\(count) Pages)"
                sharePagesAsPDF(pages: selectedOrderedPages, in: notebook, fileNameTitle: title)
            } label: {
                Label("Share PDF", systemImage: "square.and.arrow.up")
                    .foregroundStyle(Theme.Ink.primary)
            }
            .buttonStyle(.plain)
            .disabled(count == 0)
            .opacity(count == 0 ? 0.3 : 1)

            Menu {
                if otherSections.isEmpty {
                    Text("Create another section to move pages")
                } else {
                    ForEach(otherSections) { targetSection in
                        Button {
                            viewModel.movePages(
                                ids: selectedPageIDsForBatch,
                                fromSectionID: section.id,
                                toSectionID: targetSection.id,
                                in: notebook.id
                            )
                            selectedPageIDsForBatch.removeAll()
                            isSelectingPages = false
                        } label: {
                            Label(targetSection.title, systemImage: "folder")
                        }
                    }
                }
            } label: {
                Label("Move", systemImage: "folder")
                    .foregroundStyle(Theme.Ink.primary)
            }
            .disabled(count == 0 || otherSections.isEmpty)
            .opacity(count == 0 || otherSections.isEmpty ? 0.3 : 1)

            Button(role: .destructive) {
                deleteTarget = .pages(
                    notebookID: notebook.id,
                    sectionID: section.id,
                    pageIDs: selectedPageIDsForBatch
                )
            } label: {
                Label("Delete", systemImage: "trash")
                    .foregroundStyle(Theme.Ink.primary)
            }
            .buttonStyle(.plain)
            .disabled(count == 0)
            .opacity(count == 0 ? 0.3 : 1)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, Theme.Spacing.medium)
        .padding(.vertical, 10)
        .background(Theme.Ink.paper)
    }

    private func sharePagesAsPDF(pages: [Page], in notebook: Notebook, fileNameTitle: String) {
        guard !pages.isEmpty else { return }
        viewModel.flushPendingDrawings()
        let inputs = pages.map { page in
            ExportablePageInput(
                page: page,
                effectivePaperType: page.effectivePaperType(notebookDefault: notebook.defaultPaperType),
                drawingData: viewModel.loadDrawingData(for: page.id)
            )
        }
        do {
            let pdfURL = try PagePDFExporter.exportPDF(
                pages: inputs,
                fileNameTitle: fileNameTitle,
                assetDataProvider: { viewModel.loadAssetData(for: $0) }
            )
            sharedPDFItem = SharedPDFItem(url: pdfURL)
        } catch {
            viewModel.activeErrorMessage = "Could not generate PDF: \(error.localizedDescription)"
        }
    }

    // MARK: - Detail Page View

    @ViewBuilder
    private var detailColumn: some View {
        if let notebook = viewModel.selectedNotebook,
           let section = viewModel.selectedSection,
           let page = viewModel.selectedPage {
            PageEditorView(
                viewModel: viewModel,
                notebook: notebook,
                section: section,
                page: page,
                isFullScreen: columnVisibility == .detailOnly,
                onToggleFullScreen: {
                    withAnimation {
                        columnVisibility = (columnVisibility == .detailOnly) ? .doubleColumn : .detailOnly
                    }
                },
                onBackToLibrary: {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        isNotebookOpen = false
                    }
                }
            )
        } else {
            emptyState(systemImage: "doc.richtext", title: "No Page Selected") {
                EmptyView()
            }
        }
    }

    // MARK: - Rename & Delete Actions

    private func beginRename(_ target: RenameTarget) {
        renameDraftTitle = target.currentTitle
        renameTarget = target
    }

    private func commitRename(target: RenameTarget, newTitle: String) {
        switch target {
        case .notebook(let id, _):
            viewModel.renameNotebook(id: id, to: newTitle)
        case .section(let notebookID, let sectionID, _):
            viewModel.renameSection(id: sectionID, in: notebookID, to: newTitle)
        case .page(let notebookID, let sectionID, let pageID, _):
            viewModel.renamePage(id: pageID, in: sectionID, notebookID: notebookID, to: newTitle)
        }
    }

    private func commitDelete(target: DeleteTarget) {
        switch target {
        case .notebook(let id, _):
            viewModel.deleteNotebook(id: id)
        case .section(let notebookID, let sectionID, _):
            viewModel.deleteSection(id: sectionID, in: notebookID)
        case .page(let notebookID, let sectionID, let pageID, _):
            viewModel.deletePage(id: pageID, in: sectionID, notebookID: notebookID)
        case .pages(let notebookID, let sectionID, let pageIDs):
            viewModel.deletePages(ids: pageIDs, in: sectionID, notebookID: notebookID)
            selectedPageIDsForBatch.removeAll()
            isSelectingPages = false
        }
    }
}

private struct SharedPDFItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Supporting Dialog Types

private enum RenameTarget: Identifiable {
    case notebook(id: UUID, currentTitle: String)
    case section(notebookID: UUID, sectionID: UUID, currentTitle: String)
    case page(notebookID: UUID, sectionID: UUID, pageID: UUID, currentTitle: String)

    var id: String {
        switch self {
        case .notebook(let id, _): return "notebook-\(id.uuidString)"
        case .section(_, let sectionID, _): return "section-\(sectionID.uuidString)"
        case .page(_, _, let pageID, _): return "page-\(pageID.uuidString)"
        }
    }

    var currentTitle: String {
        switch self {
        case .notebook(_, let title),
             .section(_, _, let title),
             .page(_, _, _, let title):
            return title
        }
    }

    var kindLabel: String {
        switch self {
        case .notebook: return "Notebook"
        case .section: return "Section"
        case .page: return "Page"
        }
    }
}

private enum DeleteTarget: Identifiable {
    case notebook(id: UUID, title: String)
    case section(notebookID: UUID, sectionID: UUID, title: String)
    case page(notebookID: UUID, sectionID: UUID, pageID: UUID, title: String)
    case pages(notebookID: UUID, sectionID: UUID, pageIDs: Set<UUID>)

    var id: String {
        switch self {
        case .notebook(let id, _): return "notebook-\(id.uuidString)"
        case .section(_, let sectionID, _): return "section-\(sectionID.uuidString)"
        case .page(_, _, let pageID, _): return "page-\(pageID.uuidString)"
        case .pages(_, let sectionID, let pageIDs): return "pages-\(sectionID.uuidString)-\(pageIDs.count)"
        }
    }

    var title: String {
        switch self {
        case .notebook(_, let title),
             .section(_, _, let title),
             .page(_, _, _, let title):
            return title
        case .pages(_, _, let pageIDs):
            return "\(pageIDs.count) Page\(pageIDs.count == 1 ? "" : "s")"
        }
    }

    var confirmationTitle: String {
        switch self {
        case .notebook: return "Delete Notebook?"
        case .section: return "Delete Section?"
        case .page: return "Delete Page?"
        case .pages(_, _, let pageIDs): return "Delete \(pageIDs.count) Page\(pageIDs.count == 1 ? "" : "s")?"
        }
    }

    var confirmationMessage: String {
        switch self {
        case .notebook(_, let title):
            return "Deleting \"\(title)\" will permanently remove all of its sections and pages."
        case .section(_, _, let title):
            return "Deleting \"\(title)\" will permanently remove all pages inside this section."
        case .page(_, _, _, let title):
            return "Deleting \"\(title)\" cannot be undone."
        case .pages(_, _, let pageIDs):
            return "Deleting \(pageIDs.count) selected page\(pageIDs.count == 1 ? "" : "s") cannot be undone."
        }
    }
}
