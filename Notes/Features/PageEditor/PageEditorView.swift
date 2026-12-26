//
//  PageEditorView.swift
//  Notes
//
//  Responsibility: Hosts `PencilCanvasScrollView` for the selected A4
//  portrait page with slim monochrome chrome (Stage 2):
//    - Top bar: sidebar toggle, undo/redo, bookmark, notebook title,
//      then icon-only tool pill (pen/highlighter/rubber/ruler popover),
//      lasso, paste (when available), insert, saved shapes,
//      scribble-to-erase, paper, add page.
//    - Bottom-right: just "page / total".
//  Every pre-Stage-2 editor feature is preserved; only the chrome
//  shrank and lost its colour.
//  Dependencies: SwiftUI, PhotosUI, UIKit, Domain, DesignSystem, LibraryViewModel, PencilCanvasScrollView, DrawingToolMenuButton.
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

    public init(
        viewModel: LibraryViewModel,
        notebook: Notebook,
        section: NoteSection,
        page: Page,
        isFullScreen: Bool = false,
        onToggleFullScreen: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.notebook = notebook
        self.section = section
        self.page = page
        self.isFullScreen = isFullScreen
        self.onToggleFullScreen = onToggleFullScreen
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
                .padding(.trailing, Theme.Spacing.medium)
                .padding(.bottom, Theme.Spacing.small)
                .allowsHitTesting(false)
                .accessibilityLabel("Page \(pageIndicatorLabel)")
        }
        .tint(Theme.Ink.primary)
        .navigationTitle(notebook.title)
        .navigationBarTitleDisplayMode(.inline)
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
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button(action: onToggleFullScreen) {
                    Image(systemName: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 13, weight: .semibold))
                }
                .help(isFullScreen ? "Show sidebar menus" : "Hide sidebars for full-screen writing")

                HStack(spacing: 0) {
                    Button {
                        undoTriggerCount += 1
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 30, height: 26)
                    }
                    .disabled(!canUndo)
                    .buttonStyle(.plain)

                    Divider()
                        .frame(height: 14)

                    Button {
                        redoTriggerCount += 1
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 30, height: 26)
                    }
                    .disabled(!canRedo)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 3)
                .background(Theme.Ink.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth))

                Button {
                    viewModel.toggleBookmark(id: page.id, in: section.id, notebookID: notebook.id)
                } label: {
                    Image(systemName: page.isBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.Ink.primary)
                        .frame(width: 30, height: 26)
                        .background(Theme.Ink.surface, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth))
                }
                .buttonStyle(.plain)
                .help(page.isBookmarked ? "Remove bookmark" : "Bookmark this page")
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                // Compact 4-Tool Popover Button (Pen >, Highlighter >, Rubber >, Ruler)
                DrawingToolMenuButton(toolState: $viewModel.toolState, presets: $viewModel.toolSizePresets)

                // Freehand Lasso Selection Tool
                Toggle(isOn: lassoModeBinding) {
                    Label("Lasso", systemImage: "lasso")
                }
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .help("Lasso ink strokes and objects to move, recolour, copy, or cut")

                // Paste Button (enabled whenever strokes or objects are on the clipboard)
                if viewModel.canPasteFromClipboard {
                    Button {
                        viewModel.pasteFromClipboard(
                            on: page.id,
                            in: section.id,
                            notebookID: notebook.id
                        )
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                            .labelStyle(.iconOnly)
                    }
                    .help("Paste copied strokes or objects onto this page")
                }

                // Insert Menu (Text Box, Photos, Tables, Basic Shapes, Page Links)
                Menu {
                    Button {
                        viewModel.isLassoModeActive = false
                        viewModel.insertTextBox(
                            on: page.id,
                            in: section.id,
                            notebookID: notebook.id
                        )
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
                                viewModel.insertBasicShape(
                                    shapeKind,
                                    on: page.id,
                                    in: section.id,
                                    notebookID: notebook.id
                                )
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
                    Label("Insert", systemImage: "plus.square.on.square")
                        .labelStyle(.iconOnly)
                }
                .help("Insert photos, tables, basic shapes, or links to other pages")

                // Notebook Shape Library Popover Button
                Button {
                    isShapeLibraryPresented = true
                } label: {
                    Label("Shape Library", systemImage: "square.stack.3d.up")
                        .labelStyle(.iconOnly)
                }
                .help("Browse and insert saved diagram shapes from your notebook library")
                .popover(isPresented: $isShapeLibraryPresented) {
                    ShapeLibraryPopoverView(
                        viewModel: viewModel,
                        currentNotebook: notebook,
                        onPlaceShape: { item in
                            viewModel.isLassoModeActive = false
                            viewModel.placeShapeLibraryItem(
                                item,
                                on: page.id,
                                in: section.id,
                                notebookID: notebook.id
                            )
                        },
                        onDismiss: {
                            isShapeLibraryPresented = false
                        }
                    )
                }

                Toggle(isOn: $viewModel.isScribbleToEraseEnabled) {
                    Label(
                        "Scribble to Erase",
                        systemImage: viewModel.isScribbleToEraseEnabled ? "scribble.variable" : "scribble"
                    )
                }
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .help("Toggle Scribble-to-Erase gesture")

                Menu {
                    Picker(
                        "Page Paper",
                        selection: Binding<PaperType?>(
                            get: { page.paperTypeOverride },
                            set: { newOverride in
                                viewModel.setPagePaperTypeOverride(
                                    id: page.id,
                                    in: section.id,
                                    notebookID: notebook.id,
                                    to: newOverride
                                )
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
                    Label(effectivePaper.displayName, systemImage: effectivePaper.systemImageName)
                        .labelStyle(.iconOnly)
                }
                .help("Change paper style for this page")

                Button {
                    viewModel.createPage(
                        in: section.id,
                        notebookID: notebook.id,
                        afterPageID: page.id
                    )
                } label: {
                    Label("Add Page Below", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .help("Add a new page below the current page")
            }
        }
    }
}
