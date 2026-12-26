//
//  PageEditorView.swift
//  Notes
//
//  Responsibility: Hosts `PencilCanvasScrollView` for the selected A4
//  portrait page with mockup chrome (frame 03): flat slim top bar
//  (sidebar toggle + notebook title left; undo/redo/bookmark right),
//  one tool row under it with every tool visible (pen, highlighter,
//  rubber, ruler, lasso, paste when available, insert, saved shapes,
//  scribble-to-erase, paper, add page), hairline dividers, no
//  floating pills. Bottom-right: just "page / total".
//  Every editor feature is preserved; only the chrome changed.
//  Dependencies: SwiftUI, PhotosUI, UIKit, Domain, DesignSystem, LibraryViewModel, PencilCanvasScrollView, DrawingToolButtons.
//

import PhotosUI
import SwiftUI
import UIKit

public struct PageEditorView: View {
    @Bindable var viewModel: LibraryViewModel
    let notebook: Notebook
    let section: NoteSection
    let page: Page
    let isFullScreen: Bool
    let onToggleFullScreen: () -> Void
    let onBackToLibrary: () -> Void

    @State private var canUndo: Bool = false
    @State private var canRedo: Bool = false
    @State private var undoTriggerCount: Int = 0
    @State private var redoTriggerCount: Int = 0
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isPhotoPickerPresented: Bool = false
    @State private var isPageLinkPickerPresented: Bool = false
    @State private var isShapeLibraryPresented: Bool = false
    @State private var isSaveShapePromptPresented: Bool = false
    @State private var shapeLabelDraft: String = "Shape"
    @State private var pendingSaveStrokes: (data: Data, bounds: CGRect, png: Data)?
    @State private var sharedPDFURL: SharedPagePDF?

    public init(
        viewModel: LibraryViewModel,
        notebook: Notebook,
        section: NoteSection,
        page: Page,
        isFullScreen: Bool = false,
        onToggleFullScreen: @escaping () -> Void = {},
        onBackToLibrary: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.notebook = notebook
        self.section = section
        self.page = page
        self.isFullScreen = isFullScreen
        self.onToggleFullScreen = onToggleFullScreen
        self.onBackToLibrary = onBackToLibrary
    }

    private var effectivePaper: PaperType {
        page.effectivePaperType(notebookDefault: notebook.defaultPaperType)
    }

    /// Bottom-right indicator: just "page / total", nothing else.
    private var pageIndicatorLabel: String {
        if let idx = section.pages.firstIndex(where: { $0.id == page.id }) {
            return "\(idx + 1) / \(section.pages.count)"
        }
        return "1 / \(max(section.pages.count, 1))"
    }

    private var lassoModeBinding: Binding<Bool> {
        Binding<Bool>(
            get: { viewModel.isLassoModeActive },
            set: { newValue in
                viewModel.isLassoModeActive = newValue
                if newValue {
                    viewModel.selectedObjectID = nil
                }
            }
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            editorTopBar
            Divider().overlay(Theme.Ink.hairline)
            editorToolRow
            Divider().overlay(Theme.Ink.hairline)
            canvasView
        }
        .background(Theme.Ink.paper)
        .toolbar(.hidden, for: .navigationBar)
        .tint(Theme.Ink.primary)
        .sheet(isPresented: $isPageLinkPickerPresented) {
            PageLinkPickerSheet(
                notebooks: viewModel.notebooks,
                currentPageID: page.id,
                onSelectPage: { selectedTargetPage, selectedTargetSection, selectedTargetNotebook in
                    viewModel.insertPageLink(
                        targetPageID: selectedTargetPage.id,
                        targetSectionID: selectedTargetSection.id,
                        targetNotebookID: selectedTargetNotebook.id,
                        title: selectedTargetPage.title,
                        on: page.id,
                        in: section.id,
                        notebookID: notebook.id
                    )
                },
                onDismiss: {
                    isPageLinkPickerPresented = false
                }
            )
        }
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $selectedPhotoItem,
            matching: .images
        )
        .sheet(item: $sharedPDFURL) { item in
            ActivityView(activityItems: [item.url])
                .presentationDetents([.medium, .large])
        }
        .alert("Save to Shape Library", isPresented: $isSaveShapePromptPresented) {
            TextField("Shape Name", text: $shapeLabelDraft)
            Button("Cancel", role: .cancel) {
                pendingSaveStrokes = nil
            }
            Button("Save") {
                if let payload = pendingSaveStrokes {
                    let trimmed = shapeLabelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalLabel = trimmed.isEmpty ? "Shape" : trimmed
                    viewModel.saveToShapeLibrary(
                        label: finalLabel,
                        strokeDrawingData: payload.data,
                        sourceBounds: payload.bounds,
                        previewPNGData: payload.png,
                        notebookID: notebook.id
                    )
                }
                pendingSaveStrokes = nil
            }
        } message: {
            Text("Enter a name for this shape to reuse it across your notes.")
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task { @MainActor in
                defer { selectedPhotoItem = nil }
                if let rawData = try? await newItem.loadTransferable(type: Data.self),
                   let uiImage = UIImage(data: rawData) {
                    let normalizedData = uiImage.pngData() ?? rawData
                    viewModel.insertImageObject(
                        imageData: normalizedData,
                        intrinsicSize: uiImage.size,
                        on: page.id,
                        in: section.id,
                        notebookID: notebook.id
                    )
                }
            }
        }
        .onChange(of: viewModel.toolState) { _, _ in
            // Picking or adjusting an ink tool returns focus to drawing
            viewModel.selectedObjectID = nil
            viewModel.isLassoModeActive = false
        }
    }

    // MARK: - Flat slim top bar (mockup frame 03, no floating pills)

    private var editorTopBar: some View {
        HStack(spacing: 4) {
            Button(action: onBackToLibrary) {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Library")
                        .font(.system(size: 13))
                }
                .foregroundStyle(Theme.Ink.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Library")

            Text("\(notebook.title) / \(section.title) / \(page.title)")
                .font(.system(size: 13))
                .foregroundStyle(Theme.Ink.secondary)
                .lineLimit(1)
                .padding(.leading, 6)

            Spacer()

            // Edit mode pill (guide photo). Read arrives with reader
            // mode in Stage 3; no fake segment until then.
            Text("Edit")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.Ink.onFilled)
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(Theme.Ink.filled, in: Capsule())
                .accessibilityLabel("Edit mode")

            iconButton(systemName: "arrow.uturn.backward", help: "Undo", isEnabled: canUndo) {
                undoTriggerCount += 1
            }
            iconButton(systemName: "arrow.uturn.forward", help: "Redo", isEnabled: canRedo) {
                redoTriggerCount += 1
            }
            iconButton(
                systemName: page.isBookmarked ? "bookmark.fill" : "bookmark",
                help: page.isBookmarked ? "Remove bookmark" : "Bookmark this page"
            ) {
                viewModel.toggleBookmark(id: page.id, in: section.id, notebookID: notebook.id)
            }
            iconButton(systemName: "square.and.arrow.up", help: "Share page as PDF") {
                sharePageAsPDF()
            }
            Menu {
                Button {
                    viewModel.createPage(in: section.id, notebookID: notebook.id, afterPageID: page.id)
                } label: {
                    Label("Add Page Below", systemImage: "plus")
                }
                Button {
                    viewModel.toggleBookmark(id: page.id, in: section.id, notebookID: notebook.id)
                } label: {
                    Label(page.isBookmarked ? "Remove Bookmark" : "Bookmark Page", systemImage: "bookmark")
                }
                Button(action: onToggleFullScreen) {
                    Label(
                        isFullScreen ? "Show Sidebars" : "Hide Sidebars",
                        systemImage: "sidebar.left"
                    )
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.Ink.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .help("More")
            .accessibilityLabel("More")
        }
        .padding(.horizontal, Theme.Spacing.small)
        .frame(height: 40)
    }

    private func sharePageAsPDF() {
        viewModel.flushPendingDrawings()
        let input = ExportablePageInput(
            page: page,
            effectivePaperType: effectivePaper,
            drawingData: viewModel.loadDrawingData(for: page.id)
        )
        do {
            let url = try PagePDFExporter.exportPDF(
                pages: [input],
                fileNameTitle: page.title,
                assetDataProvider: { viewModel.loadAssetData(for: $0) }
            )
            sharedPDFURL = SharedPagePDF(url: url)
        } catch {
            viewModel.activeErrorMessage = "Could not generate PDF: \(error.localizedDescription)"
        }
    }

    // MARK: - Tool row: every tool visible at once

    private var editorToolRow: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)

            // Drawing group
            HStack(spacing: 2) {
                DrawingToolButtons(toolState: $viewModel.toolState, presets: $viewModel.toolSizePresets)
                iconButton(
                    systemName: "lasso",
                    help: "Lasso ink strokes and objects to move, recolour, copy, or cut",
                    isSelected: viewModel.isLassoModeActive
                ) {
                    lassoModeBinding.wrappedValue.toggle()
                }
                iconButton(
                    systemName: viewModel.isScribbleToEraseEnabled ? "scribble.variable" : "scribble",
                    help: "Toggle Scribble-to-Erase gesture",
                    isSelected: viewModel.isScribbleToEraseEnabled
                ) {
                    viewModel.isScribbleToEraseEnabled.toggle()
                }
            }
            .padding(4)
            .background(Theme.Ink.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth))

            // Page group
            HStack(spacing: 2) {
                if viewModel.canPasteFromClipboard {
                    iconButton(systemName: "doc.on.clipboard", help: "Paste copied strokes or objects onto this page") {
                        viewModel.pasteFromClipboard(on: page.id, in: section.id, notebookID: notebook.id)
                    }
                }
                insertMenu
                iconButton(systemName: "square.stack.3d.up", help: "Browse and insert saved diagram shapes from your notebook library") {
                    isShapeLibraryPresented = true
                }
                .popover(isPresented: $isShapeLibraryPresented, arrowEdge: .top) {
                    ShapeLibraryPopoverView(
                        viewModel: viewModel,
                        currentNotebook: notebook,
                        onPlaceShape: { item in
                            viewModel.isLassoModeActive = false
                            viewModel.placeShapeLibraryItem(item, on: page.id, in: section.id, notebookID: notebook.id)
                        },
                        onDismiss: { isShapeLibraryPresented = false }
                    )
                }
                paperMenu
                iconButton(systemName: "plus", help: "Add a new page below the current page") {
                    viewModel.createPage(in: section.id, notebookID: notebook.id, afterPageID: page.id)
                }
            }
            .padding(4)
            .background(Theme.Ink.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth))

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, 6)
    }

    private var toolDivider: some View {
        Divider()
            .frame(height: 20)
            .padding(.horizontal, 4)
    }

    /// Small flat icon button; selected = filled ink circle, paper icon.
    private func iconButton(
        systemName: String,
        help: String,
        isSelected: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isSelected ? Theme.Ink.onFilled : Theme.Ink.primary)
                .frame(width: 36, height: 36)
                .background(isSelected ? Theme.Ink.filled : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.3)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var insertMenu: some View {
        Menu {
            Button {
                viewModel.isLassoModeActive = false
                viewModel.insertTextBox(on: page.id, in: section.id, notebookID: notebook.id)
            } label: {
                Label("Text Box", systemImage: "character.textbox")
            }
            Button {
                isPhotoPickerPresented = true
            } label: {
                Label("Insert Photo…", systemImage: "photo.on.rectangle.angled")
            }
            Divider()
            Section("Tables") {
                Button {
                    viewModel.insertTable(rows: 4, columns: 3, hasHeaderRow: true, on: page.id, in: section.id, notebookID: notebook.id)
                } label: {
                    Label("Table (3 × 4 - Notes)", systemImage: "tablecells")
                }
                Button {
                    viewModel.insertTable(rows: 5, columns: 2, hasHeaderRow: true, on: page.id, in: section.id, notebookID: notebook.id)
                } label: {
                    Label("Table (2 × 5 - Terms)", systemImage: "tablecells")
                }
                Button {
                    viewModel.insertTable(rows: 4, columns: 4, hasHeaderRow: true, on: page.id, in: section.id, notebookID: notebook.id)
                } label: {
                    Label("Table (4 × 4 - Grid)", systemImage: "tablecells")
                }
            }
            Divider()
            Section("Basic Shapes") {
                ForEach(BasicShapeKind.allCases) { shapeKind in
                    Button {
                        viewModel.insertBasicShape(shapeKind, on: page.id, in: section.id, notebookID: notebook.id)
                    } label: {
                        Label(shapeKind.displayName, systemImage: shapeKind.systemImageName)
                    }
                }
            }
            Divider()
            Section("Page Links") {
                Button {
                    isPageLinkPickerPresented = true
                } label: {
                    Label("Link to Page…", systemImage: "link.badge.plus")
                }
            }
        } label: {
            Image(systemName: "plus.square.on.square")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.Ink.primary)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .help("Insert photos, tables, basic shapes, or links to other pages")
        .accessibilityLabel("Insert")
    }

    private var paperMenu: some View {
        Menu {
            Picker(
                "Page Paper",
                selection: Binding<PaperType?>(
                    get: { page.paperTypeOverride },
                    set: { newOverride in
                        viewModel.setPagePaperTypeOverride(id: page.id, in: section.id, notebookID: notebook.id, to: newOverride)
                    }
                )
            ) {
                Text("Notebook Default (\(notebook.defaultPaperType.displayName))")
                    .tag(PaperType?.none)
                Divider()
                ForEach(PaperType.allCases) { paper in
                    Label(paper.displayName, systemImage: paper.systemImageName)
                        .tag(PaperType?.some(paper))
                }
            }
        } label: {
            Image(systemName: effectivePaper.systemImageName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.Ink.primary)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .help("Change paper style for this page")
        .accessibilityLabel("Page paper")
    }

    private var canvasView: some View {
        PencilCanvasScrollView(
            pageID: page.id,
            paperType: effectivePaper,
            initialDrawingData: viewModel.loadDrawingData(for: page.id),
            pageObjects: page.objects,
            selectedObjectID: viewModel.selectedObjectID,
            isLassoModeActive: viewModel.isLassoModeActive,
            toolState: viewModel.toolState,
            isScribbleToEraseEnabled: viewModel.isScribbleToEraseEnabled,
            undoTriggerCount: undoTriggerCount,
            redoTriggerCount: redoTriggerCount,
            canGoToPreviousPage: viewModel.canGoToPreviousPage,
            assetDataProvider: { assetID in
                viewModel.loadAssetData(for: assetID)
            },
            onDrawingChanged: { updatedData in
                viewModel.scheduleDrawingAutosave(updatedData, for: page.id)
            },
            onSelectObject: { objectID in
                if objectID != nil {
                    viewModel.isLassoModeActive = false
                }
                viewModel.selectedObjectID = objectID
            },
            onUpdateObjectLive: { updatedObject, persistImmediately in
                viewModel.updatePageObject(
                    updatedObject,
                    on: page.id,
                    in: section.id,
                    notebookID: notebook.id,
                    persistImmediately: persistImmediately
                )
            },
            onReplaceAllObjects: { replacedObjects in
                viewModel.setPageObjects(
                    replacedObjects,
                    on: page.id,
                    in: section.id,
                    notebookID: notebook.id
                )
            },
            onCopyObject: { objectID in
                viewModel.copySingleObjectToClipboard(
                    id: objectID,
                    on: page.id,
                    in: section.id,
                    notebookID: notebook.id
                )
            },
            onCopyLassoPayload: { strokeData, strokeBounds, objectIDs in
                viewModel.copyObjectsAndStrokesToClipboard(
                    strokeDrawingData: strokeData,
                    strokeBounds: strokeBounds,
                    objectIDs: objectIDs,
                    on: page.id,
                    in: section.id,
                    notebookID: notebook.id
                )
            },
            onConvertLassoStrokesToObject: { strokeData, strokeBounds in
                viewModel.isLassoModeActive = false
                let safeW = Swift.max(PageObject.minimumDimension, strokeBounds.width)
                let safeH = Swift.max(PageObject.minimumDimension, strokeBounds.height)
                let newObj = PageObject(
                    frame: CGRect(x: strokeBounds.minX, y: strokeBounds.minY, width: safeW, height: safeH),
                    rotation: 0,
                    kind: .strokeGroup(
                        drawingData: strokeData,
                        sourceBoundsWidth: safeW,
                        sourceBoundsHeight: safeH,
                        tintColorOverride: nil
                    )
                )
                viewModel.addPageObject(
                    newObj,
                    on: page.id,
                    in: section.id,
                    notebookID: notebook.id
                )
            },
            onSaveLassoStrokesToLibrary: { strokeData, strokeBounds, previewPNG in
                pendingSaveStrokes = (strokeData, strokeBounds, previewPNG)
                shapeLabelDraft = "Shape"
                isSaveShapePromptPresented = true
            },
            onDuplicateObject: { objectID in
                viewModel.duplicatePageObject(
                    id: objectID,
                    on: page.id,
                    in: section.id,
                    notebookID: notebook.id
                )
            },
            onDeleteObject: { objectID in
                viewModel.deletePageObject(
                    id: objectID,
                    on: page.id,
                    in: section.id,
                    notebookID: notebook.id
                )
            },
            onUndoStateChanged: { updatedCanUndo, updatedCanRedo in
                canUndo = updatedCanUndo
                canRedo = updatedCanRedo
            },
            onPencilDoubleTap: {
                viewModel.selectedObjectID = nil
                viewModel.isLassoModeActive = false
                viewModel.toolState.handlePencilDoubleTapToggleEraser()
            },
            onSwipeToNextPage: {
                viewModel.goToNextOrCreatePage()
            },
            onSwipeToPreviousPage: {
                viewModel.goToPreviousPage()
            },
            onNavigateToPage: { targetPageID, targetSecID, targetNbID in
                viewModel.navigateToPage(pageID: targetPageID, sectionID: targetSecID, notebookID: targetNbID)
            }
        )
        .ignoresSafeArea(edges: .bottom)
        .overlay(alignment: .bottomTrailing) {
            Text(pageIndicatorLabel)
                .font(.caption2)
                .foregroundStyle(Theme.Ink.secondary)
                .monospacedDigit()
                .padding(.trailing, 20)
                .padding(.bottom, 12)
                .allowsHitTesting(false)
                .accessibilityLabel("Page \(pageIndicatorLabel)")
        }
    }
}

private struct SharedPagePDF: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
