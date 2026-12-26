//
//  PageEditorView.swift
//  Notes
//
//  Responsibility: Hosts `PencilCanvasScrollView` for the selected A4
//  portrait page. One slim chrome row: sidebar toggle, Library and a
//  truncating breadcrumb left; the twin tool pills (drawing, page)
//  centre; Edit pill, undo, redo, bookmark and share right. When the
//  row cannot fit (portrait / narrow), the pills drop to a tight row
//  under the top line so the page starts as high as possible.
//  Bottom-right: just "page / total".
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
    @State private var chromeWidth: CGFloat = 0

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
            editorChrome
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

    // MARK: - Slim chrome: one row when it fits, tools under when not

    /// Single row if it fits (breadcrumb truncates first), otherwise
    /// the top line with the tool pills in a tight row beneath it.
    /// Uses a single `toolPills` instance driven by measured width
    /// (instead of `ViewThatFits`, which evaluates 3 copies of the
    /// popovers and menus on every state update).
    @ViewBuilder
    private var editorChrome: some View {
        Group {
            if chromeWidth == 0 || chromeWidth >= 820 {
                singleRowChrome(breadcrumbMaxWidth: 200)
            } else if chromeWidth >= 700 {
                singleRowChrome(breadcrumbMaxWidth: 88)
            } else {
                VStack(spacing: 0) {
                    topLine
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        toolPills
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.Spacing.small)
                    .padding(.bottom, 6)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            chromeWidth = newWidth
        }
    }

    private func singleRowChrome(breadcrumbMaxWidth: CGFloat) -> some View {
        HStack(spacing: 6) {
            leftCluster(breadcrumbMaxWidth: breadcrumbMaxWidth)
            Spacer(minLength: 8)
            toolPills
            Spacer(minLength: 8)
            rightCluster
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, 4)
    }

    private var topLine: some View {
        HStack(spacing: 6) {
            leftCluster(breadcrumbMaxWidth: 200)
            Spacer(minLength: 8)
            rightCluster
        }
        .padding(.horizontal, Theme.Spacing.small)
        .frame(height: 40)
    }

    private func leftCluster(breadcrumbMaxWidth: CGFloat) -> some View {
        HStack(spacing: 2) {
            iconButton(
                systemName: "sidebar.left",
                help: isFullScreen ? "Show sidebar" : "Hide sidebar",
                size: 32,
                action: onToggleFullScreen
            )
            Button(action: onBackToLibrary) {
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

            Text("\(notebook.title) / \(section.title) / \(page.title)")
                .font(.system(size: 13))
                .foregroundStyle(Theme.Ink.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: breadcrumbMaxWidth, alignment: .leading)
                .layoutPriority(-1)
                .padding(.leading, 4)
        }
    }

    private var rightCluster: some View {
        HStack(spacing: 2) {
            // Edit mode pill. Read arrives with reader mode in
            // Stage 3; no fake segment until then.
            Text("Edit")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.Ink.onFilled)
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(Theme.Ink.filled, in: Capsule())
                .accessibilityLabel("Edit mode")

            iconButton(systemName: "arrow.uturn.backward", help: "Undo", isEnabled: canUndo, size: 32) {
                undoTriggerCount += 1
            }
            iconButton(systemName: "arrow.uturn.forward", help: "Redo", isEnabled: canRedo, size: 32) {
                redoTriggerCount += 1
            }
            iconButton(
                systemName: page.isBookmarked ? "bookmark.fill" : "bookmark",
                help: page.isBookmarked ? "Remove bookmark" : "Bookmark this page",
                size: 32
            ) {
                viewModel.toggleBookmark(id: page.id, in: section.id, notebookID: notebook.id)
            }
            iconButton(systemName: "square.and.arrow.up", help: "Share page as PDF", size: 32) {
                sharePageAsPDF()
            }
        }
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

    // MARK: - Twin tool pills: every tool visible at once

    private var toolPills: some View {
        HStack(spacing: 10) {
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
            .padding(3)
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
            .padding(3)
            .background(Theme.Ink.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth))
        }
    }

    /// Small flat icon button; selected = filled ink circle, paper icon.
    private func iconButton(
        systemName: String,
        help: String,
        isSelected: Bool = false,
        isEnabled: Bool = true,
        size: CGFloat = 36,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isSelected ? Theme.Ink.onFilled : Theme.Ink.primary)
                .frame(width: size, height: size)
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
