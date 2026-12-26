//
//  PencilCanvasScrollView.swift
//  Notes
//
//  Responsibility: UIKit wrapper (`UIViewRepresentable`) hosting an A4 portrait `PKCanvasView` (595 x 842 pt) inside a zoomable/pannable `UIScrollView`.
//  Design notes:
//    - Paper background (`PaperBackgroundView` via `UIHostingController`) sits behind the transparent `PKCanvasView` inside the same zoom container view so paper and ink zoom together, while paper is never drawn into `PKDrawing`.
//    - Editing fit-width zoom (Stage 2):
//      * Minimum zoom maps the page width to the available editor width
//        (`PageGeometry.editingMinimumZoomScale`), recomputed on
//        rotation/resize; the page cannot be zoomed out below fit-width,
//        zooming in for detail is unrestricted up to the maximum.
//      * Editing opens at fit-width; a page at fit-width follows it
//        across resizes, a zoomed-in page keeps its scale (clamped up
//        to the new minimum if needed).
//      * When pinching near fit-width (`±8%`), snaps cleanly to it.
//      * Double-tap toggles between fit-width and 2x fit-width.
//    - Swipe Page Turning at Any Zoom + Slide Animation:
//      * Swiping left/right turns pages not only at base zoom, but also at any zoom level whenever the page fits horizontally (such as Fit-to-Width) or is scrolled to its left/right edge.
//      * Plays a smooth horizontal page-slide transition (`CATransition` `.push`) when moving to the next or previous page.
//  Dependencies: SwiftUI, UIKit, PencilKit, QuartzCore, Domain, DesignSystem.
//

import PencilKit
import QuartzCore
import SwiftUI
import UIKit

public struct PencilCanvasScrollView: UIViewRepresentable {
    public let pageID: UUID
    public let paperType: PaperType
    public let initialDrawingData: Data?
    public let pageObjects: [PageObject]
    public let selectedObjectID: UUID?
    public let isLassoModeActive: Bool
    public let toolState: DrawingToolState
    public let isScribbleToEraseEnabled: Bool
    public let undoTriggerCount: Int
    public let redoTriggerCount: Int
    public let canGoToPreviousPage: Bool
    public let assetDataProvider: (UUID) -> Data?
    public let onDrawingChanged: (Data) -> Void
    public let onSelectObject: (UUID?) -> Void
    public let onUpdateObjectLive: (PageObject, Bool) -> Void
    public let onReplaceAllObjects: ([PageObject]) -> Void
    public let onCopyObject: (UUID) -> Void
    public let onCopyLassoPayload: (Data?, CGRect?, Set<UUID>) -> Void
    public let onConvertLassoStrokesToObject: (Data, CGRect) -> Void
    public let onSaveLassoStrokesToLibrary: (Data, CGRect, Data) -> Void
    public let onDuplicateObject: (UUID) -> Void
    public let onDeleteObject: (UUID) -> Void
    public let onUndoStateChanged: (Bool, Bool) -> Void
    public let onPencilDoubleTap: () -> Void
    public var onSwipeToNextPage: (() -> Void)?
    public var onSwipeToPreviousPage: (() -> Void)?
    public var onNavigateToPage: ((UUID, UUID, UUID) -> Void)?

    public static let minimumZoomScale: CGFloat = 0.85
    public static let maximumZoomScale: CGFloat = 5.0
    /// The page container (and PKCanvasView) is built at this many
    /// times A4 size, and the scroll view zooms *down* from there:
    /// scroll zoom 1.0 == effective zoom `canvasScaleFactor` (the
    /// maximum), fit-width is a small scroll zoom. PencilKit ignores
    /// `contentScaleFactor` and rasterises ink at canvas-bounds
    /// resolution, so a page-sized canvas magnified by the scroll
    /// view's zoom transform is a stretched bitmap (blurry ink).
    /// Building the canvas at max-zoom size means PencilKit itself
    /// renders the vector strokes at that size and the scroll view
    /// never magnifies ink past its native resolution — the same
    /// reason vector apps (Concepts) stay sharp: strokes are
    /// re-rendered at the displayed size, never scaled up as pixels.
    /// Stored drawings stay in A4 page points; they are transformed
    /// by this factor on load and inverse-transformed on save.
    public static let canvasScaleFactor: CGFloat = maximumZoomScale
    public static var canvasSize: CGSize {
        CGSize(width: PageGeometry.a4Width * canvasScaleFactor,
               height: PageGeometry.a4Height * canvasScaleFactor)
    }
    /// Effective (page-points-to-screen-points) zoom for a raw
    /// UIScrollView zoomScale under the scaled-canvas scheme.
    public static func effectiveZoom(forScrollZoom scrollZoom: CGFloat) -> CGFloat {
        scrollZoom * canvasScaleFactor
    }
    public static func scrollZoom(forEffectiveZoom effectiveZoom: CGFloat) -> CGFloat {
        effectiveZoom / canvasScaleFactor
    }
    public static let rulerScaleFactor: CGFloat = 0.75

    /// Minimum horizontal finger drag distance (in points) beyond the edge (or across the page) required to trigger a page turn.
    public static let pageTurnRequiredDragDistance: CGFloat = 115.0
    /// Minimum horizontal fling velocity (in points/sec) that can also assist a deliberate page turn when dragged at least 75 pt.
    public static let pageTurnMinimumFlingVelocity: CGFloat = 650.0
    /// Duration (in seconds) of the horizontal page-slide animation.
    public static let pageTurnAnimationDuration: CFTimeInterval = 0.42

    public init(
        pageID: UUID,
        paperType: PaperType,
        initialDrawingData: Data?,
        pageObjects: [PageObject] = [],
        selectedObjectID: UUID? = nil,
        isLassoModeActive: Bool = false,
        toolState: DrawingToolState,
        isScribbleToEraseEnabled: Bool,
        undoTriggerCount: Int = 0,
        redoTriggerCount: Int = 0,
        canGoToPreviousPage: Bool = false,
        assetDataProvider: @escaping (UUID) -> Data? = { _ in nil },
        onDrawingChanged: @escaping (Data) -> Void,
        onSelectObject: @escaping (UUID?) -> Void = { _ in },
        onUpdateObjectLive: @escaping (PageObject, Bool) -> Void = { _, _ in },
        onReplaceAllObjects: @escaping ([PageObject]) -> Void = { _ in },
        onCopyObject: @escaping (UUID) -> Void = { _ in },
        onCopyLassoPayload: @escaping (Data?, CGRect?, Set<UUID>) -> Void = { _, _, _ in },
        onConvertLassoStrokesToObject: @escaping (Data, CGRect) -> Void = { _, _ in },
        onSaveLassoStrokesToLibrary: @escaping (Data, CGRect, Data) -> Void = { _, _, _ in },
        onDuplicateObject: @escaping (UUID) -> Void = { _ in },
        onDeleteObject: @escaping (UUID) -> Void = { _ in },
        onUndoStateChanged: @escaping (Bool, Bool) -> Void = { _, _ in },
        onPencilDoubleTap: @escaping () -> Void = {},
        onSwipeToNextPage: (() -> Void)? = nil,
        onSwipeToPreviousPage: (() -> Void)? = nil,
        onNavigateToPage: ((UUID, UUID, UUID) -> Void)? = nil
    ) {
        self.pageID = pageID
        self.paperType = paperType
        self.initialDrawingData = initialDrawingData
        self.pageObjects = pageObjects
        self.selectedObjectID = selectedObjectID
        self.isLassoModeActive = isLassoModeActive
        self.toolState = toolState
        self.isScribbleToEraseEnabled = isScribbleToEraseEnabled
        self.undoTriggerCount = undoTriggerCount
        self.redoTriggerCount = redoTriggerCount
        self.canGoToPreviousPage = canGoToPreviousPage
        self.assetDataProvider = assetDataProvider
        self.onDrawingChanged = onDrawingChanged
        self.onSelectObject = onSelectObject
        self.onUpdateObjectLive = onUpdateObjectLive
        self.onReplaceAllObjects = onReplaceAllObjects
        self.onCopyObject = onCopyObject
        self.onCopyLassoPayload = onCopyLassoPayload
        self.onConvertLassoStrokesToObject = onConvertLassoStrokesToObject
        self.onSaveLassoStrokesToLibrary = onSaveLassoStrokesToLibrary
        self.onDuplicateObject = onDuplicateObject
        self.onDeleteObject = onDeleteObject
        self.onUndoStateChanged = onUndoStateChanged
        self.onPencilDoubleTap = onPencilDoubleTap
        self.onSwipeToNextPage = onSwipeToNextPage
        self.onSwipeToPreviousPage = onSwipeToPreviousPage
        self.onNavigateToPage = onNavigateToPage
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    private var isInteractiveObjectMode: Bool {
        selectedObjectID != nil
    }

    public func makeUIView(context: Context) -> UIScrollView {
        let scrollView = CenteringScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = Self.scrollZoom(forEffectiveZoom: Self.minimumZoomScale)
        scrollView.maximumZoomScale = 1.0 // == effective maximumZoomScale; never magnify past native ink resolution
        scrollView.zoomScale = Self.scrollZoom(forEffectiveZoom: 1.5) // placeholder until first viewport size applies fit-width
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = true
        scrollView.showsVerticalScrollIndicator = true
        scrollView.backgroundColor = UIColor.systemBackground
        scrollView.onViewportSizeChanged = { [weak coordinator = context.coordinator] newSize in
            coordinator?.handleViewportSizeChanged(newSize)
        }
        scrollView.isTouchOverSelectedObject = { [weak coordinator = context.coordinator] pointInPage in
            coordinator?.isPointOverSelectedObjectOrToolbar(pointInPage) ?? false
        }

        // Page container at A4 portrait points (595 x 842)
        let pageContainer = PageContainerView(frame: CGRect(origin: .zero, size: Self.canvasSize))
        // Guide photo: page slightly inset with a subtle rounded
        // hairline border; no shadow, no grey frame.
        pageContainer.backgroundColor = UIColor.systemBackground
        pageContainer.layer.cornerRadius = 8 * Self.canvasScaleFactor
        pageContainer.layer.borderWidth = Self.canvasScaleFactor
        pageContainer.layer.borderColor = UIColor.separator.cgColor
        pageContainer.clipsToBounds = false

        // 1. Background paper layer (SwiftUI PaperBackgroundView)
        // Same pattern as the objects/lasso overlays: A4 bounds in
        // page points, mapped onto the scaled container by a
        // transform. A hosting view framed at the full 5x canvas
        // size gets resized by SwiftUI to its intrinsic/window size
        // and anchored top-left, which squished the rules into the
        // top-left of the page. sizingOptions = [] stops the host
        // resizing itself; safeAreaRegions = [] stops safe-area
        // insets (e.g. sidebar open) shrinking the paper.
        let paperHost = UIHostingController(rootView: PaperBackgroundView(paperType: paperType))
        paperHost.sizingOptions = []
        paperHost.safeAreaRegions = []
        paperHost.view.bounds = CGRect(origin: .zero, size: PageGeometry.a4Size)
        paperHost.view.center = CGPoint(x: pageContainer.bounds.midX, y: pageContainer.bounds.midY)
        paperHost.view.transform = CGAffineTransform(scaleX: Self.canvasScaleFactor, y: Self.canvasScaleFactor)
        paperHost.view.autoresizingMask = []
        paperHost.view.isUserInteractionEnabled = false
        pageContainer.paperView = paperHost.view
        pageContainer.addSubview(paperHost.view)

        // 2. PageObjects overlay layer (Basic Shapes, Images, Library/Stroke objects + unified handles)
        // Expand hosting frame by 80pt on each side (with safeAreaRegions = []) so handles/toolbars extending
        // outside A4 bounds (e.g. top-edge rotate handle above y = 0) remain hit-testable without shifting coordinates.
        let objectsHost = UIHostingController(rootView: context.coordinator.makeObjectsOverlayView())
        objectsHost.sizingOptions = []
        objectsHost.safeAreaRegions = []
        // Overlay stays in A4 page coordinates; a scale transform
        // maps it onto the scaled container so gestures, object
        // frames and hit-testing keep working in page points.
        objectsHost.view.bounds = CGRect(origin: .zero, size: CGSize(
            width: PageGeometry.a4Width + 160, height: PageGeometry.a4Height + 160))
        objectsHost.view.center = CGPoint(x: pageContainer.bounds.midX, y: pageContainer.bounds.midY)
        objectsHost.view.transform = CGAffineTransform(scaleX: Self.canvasScaleFactor, y: Self.canvasScaleFactor)
        objectsHost.view.autoresizingMask = []
        objectsHost.view.backgroundColor = .clear
        objectsHost.view.isOpaque = false
        objectsHost.view.clipsToBounds = false
        objectsHost.view.isUserInteractionEnabled = isInteractiveObjectMode
        pageContainer.objectsView = objectsHost.view
        pageContainer.addSubview(objectsHost.view)

        // 3. Transparent PKCanvasView layer on top of paper
        let canvasView = PKCanvasView(frame: pageContainer.bounds)
        canvasView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.drawingPolicy = .pencilOnly
        canvasView.isScrollEnabled = false // Outer UIScrollView handles scrolling and zooming
        canvasView.delegate = context.coordinator
        canvasView.isUserInteractionEnabled = !isInteractiveObjectMode
        pageContainer.addSubview(canvasView)

        // 4. Freehand Lasso overlay layer
        let lassoHost = UIHostingController(rootView: context.coordinator.makeLassoOverlayView())
        lassoHost.sizingOptions = []
        lassoHost.safeAreaRegions = []
        pageContainer.lassoView = lassoHost.view
        lassoHost.view.bounds = CGRect(origin: .zero, size: PageGeometry.a4Size)
        lassoHost.view.center = CGPoint(x: pageContainer.bounds.midX, y: pageContainer.bounds.midY)
        lassoHost.view.transform = CGAffineTransform(scaleX: Self.canvasScaleFactor, y: Self.canvasScaleFactor)
        lassoHost.view.autoresizingMask = []
        lassoHost.view.backgroundColor = .clear
        lassoHost.view.isOpaque = false
        lassoHost.view.isUserInteractionEnabled = isLassoModeActive
        pageContainer.addSubview(lassoHost.view)

        // 5. Apple Pencil double-tap interaction -> switch to Rubber (Eraser) and back
        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = context.coordinator
        canvasView.addInteraction(pencilInteraction)

        scrollView.addSubview(pageContainer)
        scrollView.pageContainerView = pageContainer
        scrollView.contentSize = Self.canvasSize

        // Critical: Restrict scrollView panning exclusively to fingers (.direct).
        // Apple Pencil (.pencil) touches will NEVER scroll/move the canvas, guaranteeing 100% inking to PKCanvasView!
        scrollView.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]

        // Double-tap with finger to toggle between fit-width and 2x fit-width
        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        doubleTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        scrollView.addGestureRecognizer(doubleTap)

        // Single-tap with finger on scrollView to select a placed PageObject even when in Pen/Highlighter mode
        let singleFingerTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleSingleFingerTap(_:))
        )
        singleFingerTap.numberOfTapsRequired = 1
        singleFingerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        singleFingerTap.cancelsTouchesInView = false
        singleFingerTap.delegate = context.coordinator
        singleFingerTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleFingerTap)

        context.coordinator.scrollView = scrollView
        context.coordinator.pageContainerView = pageContainer
        context.coordinator.paperHostingController = paperHost
        context.coordinator.objectsHostingController = objectsHost
        context.coordinator.lassoHostingController = lassoHost
        context.coordinator.canvasView = canvasView
        context.coordinator.singleFingerTapRecognizer = singleFingerTap
        context.coordinator.previousSelectedObjectID = selectedObjectID

        context.coordinator.loadPageIfNeeded(pageID: pageID, data: initialDrawingData, objects: pageObjects)
        context.coordinator.syncObjectsLayerInteraction(isInteractive: isInteractiveObjectMode, isLassoActive: isLassoModeActive)
        context.coordinator.applyToolState(toolState, to: canvasView)

        return scrollView
    }

    public func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.parent = self
        // Keep every page layer (paper, objects, live ink, lasso)
        // rasterising at display scale × current zoom; deduped
        // inside, so this is cheap on unrelated updates.
        context.coordinator.updateRenderScale(for: Self.effectiveZoom(forScrollZoom: scrollView.zoomScale), in: scrollView)
        context.coordinator.loadPageIfNeeded(pageID: pageID, data: initialDrawingData, objects: pageObjects)
        if context.coordinator.shouldFlushTextBoxBeforeExternalChange(
            currentObjects: pageObjects,
            selectedObjectID: selectedObjectID
        ) {
            context.coordinator.textBoxUndoBridge.flushPendingEditIfNeeded()
        }
        context.coordinator.recordExternalObjectAdditionOrDeletionIfNeeded(currentObjects: pageObjects)
        if !isLassoModeActive && context.coordinator.activeLassoSelection != nil {
            context.coordinator.activeLassoSelection = nil
        }
        if context.coordinator.previousSelectedObjectID != nil && selectedObjectID == nil {
            context.coordinator.pageContainerView?.endEditing(true)
        }
        context.coordinator.previousSelectedObjectID = selectedObjectID
        context.coordinator.objectsHostingController?.rootView = context.coordinator.makeObjectsOverlayView()
        context.coordinator.objectsHostingController?.view.setNeedsLayout()
        context.coordinator.lassoHostingController?.rootView = context.coordinator.makeLassoOverlayView()
        context.coordinator.syncObjectsLayerInteraction(isInteractive: isInteractiveObjectMode, isLassoActive: isLassoModeActive)
        if let canvasView = context.coordinator.canvasView {
            context.coordinator.applyToolState(toolState, to: canvasView)
            context.coordinator.handleUndoRedoTriggersIfNeeded(
                undoTriggerCount: undoTriggerCount,
                redoTriggerCount: redoTriggerCount,
                on: canvasView
            )
        }
    }

    // MARK: - Coordinator

    @MainActor
    public final class Coordinator: NSObject, UIScrollViewDelegate, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
        var parent: PencilCanvasScrollView
        weak var scrollView: CenteringScrollView?
        weak var pageContainerView: UIView?
        var paperHostingController: UIHostingController<PaperBackgroundView>?
        var objectsHostingController: UIHostingController<PageObjectsOverlayView>?
        var lassoHostingController: UIHostingController<LassoSelectionOverlayView>?
        weak var canvasView: PKCanvasView?
        weak var singleFingerTapRecognizer: UITapGestureRecognizer?
        var previousSelectedObjectID: UUID?

        var activeLassoSelection: ActiveLassoSelection?
        let textBoxUndoBridge = TextBoxUndoBridge()
        private var currentLoadedPageID: UUID?
        private var isProgrammaticDrawingUpdate = false
        private var isProgrammaticObjectsUpdate = false
        private var didRegisterObjectUndoInCurrentRunLoop = false
        private var previousDrawingSnapshot = PKDrawing()
        private var previousObjectsSnapshot: [PageObject] = []
        private var lastAppliedToolState: DrawingToolState?
        private var lastHandledUndoTriggerCount: Int = 0
        private var lastHandledRedoTriggerCount: Int = 0
        /// Display scale × zoom the page layers currently render at.
        private(set) var currentRenderScale: CGFloat = 0
        private var lastPaperType: PaperType?
        private var hasAppliedInitialZoom = false
        private var isTrackingFitWidth = true
        private var lastViewportWidth: CGFloat = 0
        private var pendingTransitionSubtype: CATransitionSubtype?
        private var dragStartWasAtLeftEdge = false
        private var dragStartWasAtRightEdge = false

        init(parent: PencilCanvasScrollView) {
            self.parent = parent
            self.lastHandledUndoTriggerCount = parent.undoTriggerCount
            self.lastHandledRedoTriggerCount = parent.redoTriggerCount
            self.previousObjectsSnapshot = parent.pageObjects
            super.init()
            self.textBoxUndoBridge.onUncommittedEditStateChanged = { [weak self] in
                guard let self, let canvasView = self.canvasView else { return }
                self.notifyUndoState(for: canvasView)
            }
        }

        func isPointOverSelectedObjectOrToolbar(_ pointInPage: CGPoint) -> Bool {
            guard let selectedID = parent.selectedObjectID,
                  let selectedObj = parent.pageObjects.first(where: { $0.id == selectedID }) else {
                return false
            }
            if selectedObj.contains(pagePoint: pointInPage, tolerance: 48.0) {
                return true
            }
            return PageObjectsOverlayView.estimatedToolbarRect(for: selectedObj).contains(pointInPage)
        }

        func shouldFlushTextBoxBeforeExternalChange(currentObjects: [PageObject], selectedObjectID: UUID?) -> Bool {
            guard textBoxUndoBridge.hasUncommittedEdit else { return false }
            return currentObjects.count != previousObjectsSnapshot.count || selectedObjectID != previousSelectedObjectID
        }

        func makeObjectsOverlayView() -> PageObjectsOverlayView {
            let interactive = parent.selectedObjectID != nil
            let pageID = parent.pageID
            return PageObjectsOverlayView(
                pageID: pageID,
                objects: parent.pageObjects,
                selectedObjectID: parent.selectedObjectID,
                isInteractive: interactive,
                renderScale: max(min(currentRenderScale, 6), 2), // capped: full-page raster at max zoom would be huge
                textBoxUndoBridge: textBoxUndoBridge,
                assetDataProvider: parent.assetDataProvider,
                onSelectObject: { [weak self] selectedID in
                    self?.parent.onSelectObject(selectedID)
                },
                onUpdateObjectLive: { [weak self] updatedObject, persistImmediately in
                    guard let self else { return }
                    self.isProgrammaticObjectsUpdate = true
                    self.parent.onUpdateObjectLive(updatedObject, persistImmediately)
                    self.isProgrammaticObjectsUpdate = false
                },
                onCommitObjectsChange: { [weak self] before, after in
                    self?.registerUndoForObjectChange(pageID: pageID, from: before, to: after, actionName: "Modify Object")
                },
                onCommitTextBoxEdit: { [weak self] editPageID, objectID, before, after in
                    self?.commitTextBoxEdit(pageID: editPageID, objectID: objectID, from: before, to: after)
                },
                onCopyObject: { [weak self] objectID in
                    self?.parent.onCopyObject(objectID)
                },
                onDuplicateObject: { [weak self] objectID in
                    self?.parent.onDuplicateObject(objectID)
                },
                onDeleteObject: { [weak self] objectID in
                    guard let self else { return }
                    self.isProgrammaticObjectsUpdate = true
                    self.parent.onDeleteObject(objectID)
                    self.isProgrammaticObjectsUpdate = false
                },
                onNavigateToPage: { [weak self] pageID, secID, nbID in
                    self?.parent.onNavigateToPage?(pageID, secID, nbID)
                }
            )
        }

        func makeLassoOverlayView() -> LassoSelectionOverlayView {
            LassoSelectionOverlayView(
                isLassoToolActive: parent.isLassoModeActive,
                activeSelection: activeLassoSelection,
                onCompleteLassoLoop: { [weak self] polygon in
                    self?.handleLassoLoopCompleted(polygon)
                },
                onTranslateSelection: { [weak self] delta in
                    self?.handleTranslateLassoSelection(delta)
                },
                onCopySelection: { [weak self] in
                    self?.handleCopyLassoSelection()
                },
                onCutSelection: { [weak self] in
                    self?.handleCutLassoSelection()
                },
                onRecolorSelection: { [weak self] preset in
                    self?.handleRecolorLassoSelection(preset)
                },
                onConvertStrokesToObject: { [weak self] in
                    self?.handleConvertLassoStrokesToObject()
                },
                onSaveStrokesToLibrary: { [weak self] in
                    self?.handleSaveLassoStrokesToLibrary()
                },
                onDeleteSelection: { [weak self] in
                    self?.handleDeleteLassoSelection()
                },
                onClearSelection: { [weak self] in
                    self?.activeLassoSelection = nil
                    self?.refreshLassoHostingView()
                }
            )
        }

        private func refreshLassoHostingView() {
            lassoHostingController?.rootView = makeLassoOverlayView()
        }

        private func handleLassoLoopCompleted(_ polygon: LassoPolygon) {
            guard let canvasView else { return }
            let strokes = canvasView.drawing.strokes
            let strokeSamples: [[CGPoint]] = strokes.map { samplePoints(from: $0.path, maxSamples: 32).map(pagePoint(fromCanvasPoint:)) }
            let hitStrokeIndices = polygon.selectedStrokeIndices(from: strokeSamples)
            let hitObjectIDs = polygon.selectedObjectIDs(from: parent.pageObjects)

            guard !hitStrokeIndices.isEmpty || !hitObjectIDs.isEmpty else {
                activeLassoSelection = nil
                refreshLassoHostingView()
                return
            }

            // If the user lassoed a single PageObject and no ink strokes, directly select that PageObject
            if hitStrokeIndices.isEmpty, hitObjectIDs.count == 1, let singleObjectID = hitObjectIDs.first {
                activeLassoSelection = nil
                parent.onSelectObject(singleObjectID)
                return
            }

            var combinedBounds: CGRect = .null
            for idx in hitStrokeIndices where idx < strokes.count {
                combinedBounds = combinedBounds.union(pageRect(fromCanvasRect: strokes[idx].renderBounds))
            }
            for obj in parent.pageObjects where hitObjectIDs.contains(obj.id) {
                combinedBounds = combinedBounds.union(obj.rotatedBoundingBox())
            }

            guard !combinedBounds.isNull, !combinedBounds.isEmpty else {
                activeLassoSelection = nil
                refreshLassoHostingView()
                return
            }

            activeLassoSelection = ActiveLassoSelection(
                strokeIndices: hitStrokeIndices,
                objectIDs: hitObjectIDs,
                selectionBounds: combinedBounds
            )
            refreshLassoHostingView()
        }

        private func handleTranslateLassoSelection(_ delta: CGSize) {
            guard let canvasView, let selection = activeLassoSelection, !selection.isEmpty else { return }

            let oldDrawing = canvasView.drawing
            let oldObjects = parent.pageObjects

            if !selection.strokeIndices.isEmpty {
                let transform = CGAffineTransform(translationX: delta.width * PencilCanvasScrollView.canvasScaleFactor, y: delta.height * PencilCanvasScrollView.canvasScaleFactor)
                var updatedStrokes = oldDrawing.strokes
                for idx in selection.strokeIndices where idx < updatedStrokes.count {
                    updatedStrokes[idx].transform = updatedStrokes[idx].transform.concatenating(transform)
                }
                let newDrawing = PKDrawing(strokes: updatedStrokes)
                applyUndoableDrawingReplacement(from: oldDrawing, to: newDrawing, on: canvasView, actionName: "Move Selection")
            }

            if !selection.objectIDs.isEmpty {
                let newObjects = oldObjects.map { obj -> PageObject in
                    selection.objectIDs.contains(obj.id) ? obj.moved(by: delta) : obj
                }
                isProgrammaticObjectsUpdate = true
                parent.onReplaceAllObjects(newObjects)
                isProgrammaticObjectsUpdate = false
                registerUndoForObjectChange(pageID: parent.pageID, from: oldObjects, to: newObjects, actionName: "Move Selection")
            }

            activeLassoSelection?.selectionBounds = selection.selectionBounds.offsetBy(dx: delta.width, dy: delta.height)
            refreshLassoHostingView()
        }

        private func handleCopyLassoSelection() {
            guard let canvasView, let selection = activeLassoSelection, !selection.isEmpty else { return }
            let strokes = canvasView.drawing.strokes
            let selectedStrokes = selection.strokeIndices.sorted().compactMap { $0 < strokes.count ? strokes[$0] : nil }

            var strokeData: Data?
            var strokeBounds: CGRect?
            if !selectedStrokes.isEmpty {
                let subDrawing = PKDrawing(strokes: selectedStrokes)
                strokeData = pageSpaceData(fromCanvasDrawing: subDrawing)
                strokeBounds = pageRect(fromCanvasRect: subDrawing.bounds)
            }

            parent.onCopyLassoPayload(strokeData, strokeBounds, selection.objectIDs)
        }

        private func handleCutLassoSelection() {
            handleCopyLassoSelection()
            handleDeleteLassoSelection()
        }

        private func handleRecolorLassoSelection(_ preset: InkColorPreset) {
            guard let canvasView, let selection = activeLassoSelection, !selection.isEmpty else { return }
            let oldDrawing = canvasView.drawing
            let oldObjects = parent.pageObjects

            if !selection.strokeIndices.isEmpty {
                var updatedStrokes = oldDrawing.strokes
                for idx in selection.strokeIndices where idx < updatedStrokes.count {
                    let oldStroke = updatedStrokes[idx]
                    let alpha = oldStroke.ink.color.cgColor.alpha
                    let newColor = preset.pencilKitInkColor(opacity: alpha)
                    var copy = oldStroke
                    copy.ink = PKInk(oldStroke.ink.inkType, color: newColor)
                    updatedStrokes[idx] = copy
                }
                let newDrawing = PKDrawing(strokes: updatedStrokes)
                applyUndoableDrawingReplacement(from: oldDrawing, to: newDrawing, on: canvasView, actionName: "Recolour Selection")
            }

            if !selection.objectIDs.isEmpty {
                let newObjects = oldObjects.map { obj -> PageObject in
                    selection.objectIDs.contains(obj.id) ? obj.recolored(to: preset) : obj
                }
                isProgrammaticObjectsUpdate = true
                parent.onReplaceAllObjects(newObjects)
                isProgrammaticObjectsUpdate = false
                registerUndoForObjectChange(pageID: parent.pageID, from: oldObjects, to: newObjects, actionName: "Recolour Selection")
            }
            refreshLassoHostingView()
        }

        private func handleConvertLassoStrokesToObject() {
            guard let canvasView, let selection = activeLassoSelection, !selection.strokeIndices.isEmpty else { return }
            let oldDrawing = canvasView.drawing
            let strokes = oldDrawing.strokes
            let selectedStrokes = selection.strokeIndices.sorted().compactMap { $0 < strokes.count ? strokes[$0] : nil }
            guard !selectedStrokes.isEmpty else { return }

            let subDrawing = PKDrawing(strokes: selectedStrokes)
            let bounds = pageRect(fromCanvasRect: subDrawing.bounds).insetBy(dx: -4, dy: -4)
            let subData = pageSpaceData(fromCanvasDrawing: subDrawing)

            // Remove the converted strokes from the raw ink layer
            let survivingStrokes = strokes.enumerated().compactMap { idx, stroke in
                selection.strokeIndices.contains(idx) ? nil : stroke
            }
            let newDrawing = PKDrawing(strokes: survivingStrokes)
            applyUndoableDrawingReplacement(from: oldDrawing, to: newDrawing, on: canvasView, actionName: "Convert Strokes to Object")

            activeLassoSelection = nil
            refreshLassoHostingView()
            parent.onConvertLassoStrokesToObject(subData, bounds)
        }

        private func handleSaveLassoStrokesToLibrary() {
            guard let canvasView, let selection = activeLassoSelection, !selection.strokeIndices.isEmpty else { return }
            let strokes = canvasView.drawing.strokes
            let selectedStrokes = selection.strokeIndices.sorted().compactMap { $0 < strokes.count ? strokes[$0] : nil }
            guard !selectedStrokes.isEmpty else { return }

            let subDrawing = PKDrawing(strokes: selectedStrokes)
            let bounds = pageRect(fromCanvasRect: subDrawing.bounds).insetBy(dx: -4, dy: -4)
            let subData = pageSpaceData(fromCanvasDrawing: subDrawing)

            let lightTraits = UITraitCollection(userInterfaceStyle: .light)
            var previewPNG: Data?
            lightTraits.performAsCurrent {
                let img = subDrawing.image(from: subDrawing.bounds.insetBy(dx: -4 * PencilCanvasScrollView.canvasScaleFactor, dy: -4 * PencilCanvasScrollView.canvasScaleFactor), scale: 2.0 / PencilCanvasScrollView.canvasScaleFactor)
                previewPNG = img.pngData()
            }

            parent.onSaveLassoStrokesToLibrary(subData, bounds, previewPNG ?? Data())
        }

        private func handleDeleteLassoSelection() {
            guard let canvasView, let selection = activeLassoSelection, !selection.isEmpty else { return }
            let oldDrawing = canvasView.drawing
            let oldObjects = parent.pageObjects

            if !selection.strokeIndices.isEmpty {
                let survivingStrokes = oldDrawing.strokes.enumerated().compactMap { idx, stroke in
                    selection.strokeIndices.contains(idx) ? nil : stroke
                }
                let newDrawing = PKDrawing(strokes: survivingStrokes)
                applyUndoableDrawingReplacement(from: oldDrawing, to: newDrawing, on: canvasView, actionName: "Delete Selection")
            }

            if !selection.objectIDs.isEmpty {
                let newObjects = oldObjects.filter { !selection.objectIDs.contains($0.id) }
                isProgrammaticObjectsUpdate = true
                parent.onReplaceAllObjects(newObjects)
                isProgrammaticObjectsUpdate = false
                registerUndoForObjectChange(pageID: parent.pageID, from: oldObjects, to: newObjects, actionName: "Delete Selection")
            }

            activeLassoSelection = nil
            refreshLassoHostingView()
        }

        func syncObjectsLayerInteraction(isInteractive: Bool, isLassoActive: Bool) {
            guard let pageContainerView,
                  let objectsView = objectsHostingController?.view,
                  let lassoView = lassoHostingController?.view,
                  let canvasView else { return }

            if isLassoActive {
                lassoView.isUserInteractionEnabled = true
                objectsView.isUserInteractionEnabled = false
                canvasView.isUserInteractionEnabled = false
                pageContainerView.bringSubviewToFront(lassoView)
            } else if isInteractive {
                // When an object or table is selected:
                // Bring objectsView to front so finger drags on handles/controls receive touches directly!
                objectsView.isUserInteractionEnabled = true
                canvasView.isUserInteractionEnabled = false
                lassoView.isUserInteractionEnabled = false
                pageContainerView.bringSubviewToFront(objectsView)
            } else {
                // When drawing (no object selected):
                // Keep PKCanvasView in front so Apple Pencil inking flows seamlessly at 120Hz!
                canvasView.isUserInteractionEnabled = true
                objectsView.isUserInteractionEnabled = false
                lassoView.isUserInteractionEnabled = false
                pageContainerView.bringSubviewToFront(canvasView)
            }
        }

        func recordExternalObjectAdditionOrDeletionIfNeeded(currentObjects: [PageObject]) {
            guard !isProgrammaticObjectsUpdate else {
                previousObjectsSnapshot = currentObjects
                return
            }
            if currentObjects.count != previousObjectsSnapshot.count {
                let before = previousObjectsSnapshot
                let after = currentObjects
                previousObjectsSnapshot = currentObjects
                registerUndoForObjectChange(pageID: parent.pageID, from: before, to: after, actionName: "Object Change")
            } else {
                previousObjectsSnapshot = currentObjects
            }
        }

        func commitTextBoxEdit(
            pageID: UUID,
            objectID: UUID,
            from oldObjects: [PageObject],
            to newObjects: [PageObject]
        ) {
            guard pageID == currentLoadedPageID else { return }
            guard parent.pageObjects.contains(where: { $0.id == objectID }) else { return }
            registerUndoForObjectChange(pageID: pageID, from: oldObjects, to: newObjects, actionName: "Edit Text")
        }

        func registerUndoForObjectChange(
            pageID: UUID,
            from oldObjects: [PageObject],
            to newObjects: [PageObject],
            actionName: String
        ) {
            guard pageID == currentLoadedPageID else { return }
            previousObjectsSnapshot = newObjects
            guard let canvasView, let undoManager = canvasView.undoManager, oldObjects != newObjects else { return }
            if didRegisterObjectUndoInCurrentRunLoop && undoManager.groupsByEvent && undoManager.groupingLevel == 1 {
                // Split distinct logical object changes (e.g. flushed text edit followed by Delete/Style/Handle drag)
                // occurring within the same RunLoop turn into separate Undo steps.
                undoManager.endUndoGrouping()
                undoManager.beginUndoGrouping()
            }
            if !didRegisterObjectUndoInCurrentRunLoop {
                didRegisterObjectUndoInCurrentRunLoop = true
                DispatchQueue.main.async { [weak self] in
                    self?.didRegisterObjectUndoInCurrentRunLoop = false
                }
            }
            undoManager.registerUndo(withTarget: self) { coordinator in
                MainActor.assumeIsolated {
                    guard let canvas = coordinator.canvasView else { return }
                    coordinator.applyUndoableObjectsReplacement(
                        from: newObjects,
                        to: oldObjects,
                        on: canvas,
                        actionName: actionName
                    )
                }
            }
            undoManager.setActionName(actionName)
            notifyUndoState(for: canvasView)
        }

        private func applyUndoableObjectsReplacement(
            from oldObjects: [PageObject],
            to newObjects: [PageObject],
            on canvasView: PKCanvasView,
            actionName: String
        ) {
            isProgrammaticObjectsUpdate = true
            previousObjectsSnapshot = newObjects
            parent.onReplaceAllObjects(newObjects)
            isProgrammaticObjectsUpdate = false

            canvasView.undoManager?.registerUndo(withTarget: self) { coordinator in
                MainActor.assumeIsolated {
                    guard let canvas = coordinator.canvasView else { return }
                    coordinator.applyUndoableObjectsReplacement(
                        from: newObjects,
                        to: oldObjects,
                        on: canvas,
                        actionName: actionName
                    )
                }
            }
            canvasView.undoManager?.setActionName(actionName)
            notifyUndoState(for: canvasView)
        }

        // MARK: - Viewport Sizing & Snap-to-Width

        func handleViewportSizeChanged(_ viewportSize: CGSize) {
            guard let scrollView, viewportSize.width > 100, viewportSize.height > 100 else { return }

            // Editing minimum zoom is fit-width for the current width.
            let minimum = PageGeometry.editingMinimumZoomScale(forViewportWidth: viewportSize.width)
            scrollView.minimumZoomScale = PencilCanvasScrollView.scrollZoom(forEffectiveZoom: minimum)

            if !hasAppliedInitialZoom {
                hasAppliedInitialZoom = true
                isTrackingFitWidth = true
                applyZoomScaleAndScrollToTop(minimum, on: scrollView, animated: false)
            } else {
                let targetScale = PageGeometry.zoomScaleAfterResize(
                    currentZoom: PencilCanvasScrollView.effectiveZoom(forScrollZoom: scrollView.zoomScale),
                    previousViewportWidth: lastViewportWidth,
                    newViewportWidth: viewportSize.width
                )
                isTrackingFitWidth = abs(targetScale - minimum) < 0.02
                if abs(PencilCanvasScrollView.effectiveZoom(forScrollZoom: scrollView.zoomScale) - targetScale) > 0.01 {
                    scrollView.setZoomScale(PencilCanvasScrollView.scrollZoom(forEffectiveZoom: targetScale), animated: true)
                    scrollView.centerPageContainer()
                }
                updateRenderScale(for: targetScale, in: scrollView)
            }
            lastViewportWidth = viewportSize.width
        }

        private func applyZoomScaleAndScrollToTop(_ scale: CGFloat, on scrollView: CenteringScrollView, animated: Bool) {
            let minimumEffective = PencilCanvasScrollView.effectiveZoom(forScrollZoom: scrollView.minimumZoomScale)
            let clamped = min(max(scale, minimumEffective), PencilCanvasScrollView.maximumZoomScale)
            scrollView.setZoomScale(PencilCanvasScrollView.scrollZoom(forEffectiveZoom: clamped), animated: animated)
            scrollView.centerPageContainer()
            let topOffset = CGPoint(
                x: -scrollView.contentInset.left,
                y: -scrollView.contentInset.top
            )
            scrollView.setContentOffset(topOffset, animated: animated)
            updateRenderScale(for: clamped, in: scrollView)
        }

        /// Raster scale for the SwiftUI page layers at the current
        /// effective zoom: display scale × zoom. Live ink needs no
        /// such help any more — the canvas is built at max-zoom size
        /// (see `canvasScaleFactor`), so PencilKit renders vector
        /// strokes natively at that size and zooming only ever
        /// scales ink *down* from its rendered resolution.
        func updateRenderScale(for zoomScale: CGFloat, in scrollView: UIScrollView) {
            let screenScale = scrollView.window?.screen.scale ?? UIScreen.main.scale
            let clampedZoom = min(max(zoomScale, 0.1), PencilCanvasScrollView.maximumZoomScale)
            let effectiveScale = screenScale * clampedZoom
            let scaleChanged = abs(effectiveScale - currentRenderScale) > 0.01
            currentRenderScale = effectiveScale

            // Paper: only swap the root view when something it
            // depends on actually changed, so unrelated SwiftUI
            // updates don't redraw (and flicker) the rules.
            if scaleChanged || lastPaperType != parent.paperType {
                lastPaperType = parent.paperType
                if let paperView = paperHostingController?.view {
                    // Paper is in A4 page points under a
                    // canvasScaleFactor transform (like objects), so
                    // its raster scale is display x zoom, capped.
                    Self.applyContentScaleFactor(min(effectiveScale, 6), to: paperView)
                }
                paperHostingController?.rootView = PaperBackgroundView(
                    paperType: parent.paperType,
                    displayScale: min(effectiveScale, 6)
                )
            }

            if let objectsView = objectsHostingController?.view {
                // Page-coordinate overlay under a scale transform;
                // cap raster scale for memory at extreme zoom.
                Self.applyContentScaleFactor(min(effectiveScale, 6), to: objectsView)
            }
            if scaleChanged {
                // Stroke-group objects are rasterised images; rebuild
                // them at the new scale instead of magnifying the old.
                objectsHostingController?.rootView = makeObjectsOverlayView()
            }

            if let lassoView = lassoHostingController?.view {
                Self.applyContentScaleFactor(min(effectiveScale, 6), to: lassoView)
            }
        }

        /// Sets `contentScaleFactor` on a view, optionally recursing
        /// into subviews (PencilKit renders ink in internal subviews,
        /// so setting it on the canvas alone does not reach the ink
        /// layers).
        private static func applyContentScaleFactor(
            _ scale: CGFloat,
            to view: UIView,
            recursively: Bool = false
        ) {
            if abs(view.contentScaleFactor - scale) > 0.01 {
                view.contentScaleFactor = scale
                view.setNeedsDisplay()
            }
            if recursively {
                for subview in view.subviews {
                    applyContentScaleFactor(scale, to: subview, recursively: true)
                }
            }
        }

        // MARK: - Tool State

        func applyToolState(_ state: DrawingToolState, to canvasView: PKCanvasView) {
            if canvasView.drawingPolicy != .pencilOnly {
                canvasView.drawingPolicy = .pencilOnly
            }

            if lastAppliedToolState != state {
                lastAppliedToolState = state

                let pkTool: PKTool
                switch state.activeTool {
                case .pen:
                    let color = state.penColor.pencilKitInkColor(opacity: state.penOpacity)
                    pkTool = PKInkingTool(.monoline, color: color, width: state.penWidth * PencilCanvasScrollView.canvasScaleFactor)
                case .highlighter:
                    let color = state.highlighterColor.pencilKitInkColor(opacity: state.highlighterOpacity)
                    pkTool = PKInkingTool(.marker, color: color, width: state.highlighterWidth * PencilCanvasScrollView.canvasScaleFactor)
                case .eraser:
                    switch state.eraserMode {
                    case .object:
                        pkTool = PKEraserTool(.vector)
                    case .pixel:
                        pkTool = PKEraserTool(.bitmap, width: state.eraserWidth * PencilCanvasScrollView.canvasScaleFactor)
                    }
                }
                canvasView.tool = pkTool
            }

            if canvasView.isRulerActive != state.isRulerActive {
                canvasView.isRulerActive = state.isRulerActive
            }
            if state.isRulerActive {
                DispatchQueue.main.async { [weak self] in
                    self?.adjustRulerScaleIfNeeded()
                }
            }
        }

        /// Keeps PencilKit's ruler visible and ~25% smaller (`0.75x`) when active.
        private func adjustRulerScaleIfNeeded() {
            guard let canvasView, parent.toolState.isRulerActive else { return }
            if !canvasView.isRulerActive {
                canvasView.isRulerActive = true
            }
            let effectiveZoom = max(PencilCanvasScrollView.effectiveZoom(forScrollZoom: scrollView?.zoomScale ?? 0.2), 1.0)
            // Canvas points are canvasScaleFactor x page points, so
            // the ruler needs the same factor to keep its old size.
            let targetScale = PencilCanvasScrollView.canvasScaleFactor * PencilCanvasScrollView.rulerScaleFactor / sqrt(effectiveZoom)
            Self.scaleRulerSubviews(in: canvasView, scale: targetScale)
        }

        private static func scaleRulerSubviews(in root: UIView, scale: CGFloat) {
            for subview in root.subviews {
                let typeName = String(describing: type(of: subview))
                if typeName.localizedCaseInsensitiveContains("Ruler") {
                    for child in subview.subviews {
                        child.layer.setValue(scale, forKeyPath: "transform.scale")
                    }
                } else {
                    scaleRulerSubviews(in: subview, scale: scale)
                }
            }
        }

        func handleUndoRedoTriggersIfNeeded(
            undoTriggerCount: Int,
            redoTriggerCount: Int,
            on canvasView: PKCanvasView
        ) {
            if undoTriggerCount != lastHandledUndoTriggerCount {
                lastHandledUndoTriggerCount = undoTriggerCount
                textBoxUndoBridge.flushPendingEditIfNeeded()
                if canvasView.undoManager?.canUndo == true {
                    canvasView.undoManager?.undo()
                    if canvasView.drawing != previousDrawingSnapshot {
                        previousDrawingSnapshot = canvasView.drawing
                        parent.onDrawingChanged(pageSpaceData(fromCanvasDrawing: canvasView.drawing))
                    }
                    notifyUndoState(for: canvasView)
                }
            }
            if redoTriggerCount != lastHandledRedoTriggerCount {
                lastHandledRedoTriggerCount = redoTriggerCount
                textBoxUndoBridge.flushPendingEditIfNeeded()
                if canvasView.undoManager?.canRedo == true {
                    canvasView.undoManager?.redo()
                    if canvasView.drawing != previousDrawingSnapshot {
                        previousDrawingSnapshot = canvasView.drawing
                        parent.onDrawingChanged(pageSpaceData(fromCanvasDrawing: canvasView.drawing))
                    }
                    notifyUndoState(for: canvasView)
                }
            }
        }

        private func notifyUndoState(for canvasView: PKCanvasView) {
            let canUndo = (canvasView.undoManager?.canUndo ?? false) || textBoxUndoBridge.hasUncommittedEdit
            let canRedo = canvasView.undoManager?.canRedo ?? false
            DispatchQueue.main.async { [weak self] in
                self?.parent.onUndoStateChanged(canUndo, canRedo)
            }
        }

        // MARK: - Apple Pencil Double-Tap Delegate

        @available(iOS 17.5, *)
        public func pencilInteraction(
            _ interaction: UIPencilInteraction,
            didReceiveTap tap: UIPencilInteraction.Tap
        ) {
            parent.onPencilDoubleTap()
        }

        public func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            if #unavailable(iOS 17.5) {
                parent.onPencilDoubleTap()
            }
        }

        // MARK: - Page Loading & Slide Transition

        func loadPageIfNeeded(pageID: UUID, data: Data?, objects: [PageObject]) {
            guard currentLoadedPageID != pageID, let canvasView else { return }
            let isSwitchingFromAnotherPage = (currentLoadedPageID != nil)
            if isSwitchingFromAnotherPage {
                // Discard any pending text-edit undo snapshot from the previous page before clearing undoManager,
                // so late TextBoxEditorView.dismantleUIView cannot push stale undo steps onto the new page.
                textBoxUndoBridge.discardPendingEditIfNeeded()
                pageContainerView?.endEditing(true)
            }
            currentLoadedPageID = pageID
            isProgrammaticDrawingUpdate = true
            isProgrammaticObjectsUpdate = true
            defer {
                isProgrammaticDrawingUpdate = false
                isProgrammaticObjectsUpdate = false
            }

            // Play smooth page-slide animation when switching pages
            if isSwitchingFromAnotherPage, let pageContainerView {
                let transition = CATransition()
                transition.type = .push
                transition.subtype = pendingTransitionSubtype ?? .fromRight
                transition.duration = PencilCanvasScrollView.pageTurnAnimationDuration
                transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                pageContainerView.layer.add(transition, forKey: "pageTurnSlide")
                pendingTransitionSubtype = nil
            }

            previousObjectsSnapshot = objects

            if let data, let decoded = try? PKDrawing(data: data) {
                // Snap legacy near-black/near-white ink to exact black/white
                // so PencilKit inverts it in Dark Mode instead of leaving it
                // near-invisible on dark paper. Stored drawings are in
                // A4 page points; the canvas works in scaled points.
                let adapted = decoded.withAdaptiveMonochromeInk()
                    .transformed(using: CGAffineTransform(
                        scaleX: PencilCanvasScrollView.canvasScaleFactor,
                        y: PencilCanvasScrollView.canvasScaleFactor))
                canvasView.drawing = adapted
                previousDrawingSnapshot = adapted
            } else {
                let empty = PKDrawing()
                canvasView.drawing = empty
                previousDrawingSnapshot = empty
            }
            canvasView.undoManager?.removeAllActions()
            didRegisterObjectUndoInCurrentRunLoop = false

            // Preserve the user's current zoom scale across page turns, and scroll to the top of the new page
            if let scrollView {
                scrollView.centerPageContainer()
                let topOffset = CGPoint(
                    x: -scrollView.contentInset.left,
                    y: max(-scrollView.contentInset.top, scrollView.contentOffset.y * 0 - scrollView.contentInset.top)
                )
                scrollView.setContentOffset(topOffset, animated: false)
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, let canvas = self.canvasView else { return }
                canvas.becomeFirstResponder()
                self.notifyUndoState(for: canvas)
            }
        }

        // MARK: - UIScrollViewDelegate & Snap-to-Width

        public func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            pageContainerView
        }

        public func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? CenteringScrollView)?.centerPageContainer()
            if parent.toolState.isRulerActive {
                adjustRulerScaleIfNeeded()
            }
        }

        public func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            let viewportWidth = scrollView.bounds.width
            let fitWidth = PageGeometry.fitWidthZoomScale(forViewportWidth: viewportWidth)
            let effectiveScale = PencilCanvasScrollView.effectiveZoom(forScrollZoom: scale)
            let snapped = PageGeometry.snappedZoomScale(effectiveScale, fitWidthScale: fitWidth)

            let finalScale: CGFloat
            if abs(snapped - effectiveScale) > 0.001 {
                finalScale = snapped
                isTrackingFitWidth = true
                scrollView.setZoomScale(PencilCanvasScrollView.scrollZoom(forEffectiveZoom: snapped), animated: true)
                (scrollView as? CenteringScrollView)?.centerPageContainer()
            } else {
                finalScale = effectiveScale
                isTrackingFitWidth = abs(effectiveScale - fitWidth) < 0.02
            }

            updateRenderScale(for: finalScale, in: scrollView)
            if parent.toolState.isRulerActive {
                adjustRulerScaleIfNeeded()
            }
        }

        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scrollView else { return }
            // Fit-width is the editing minimum, so double-tap toggles
            // between fit-width and a closer 2x fit-width.
            let fitWidth = PageGeometry.editingMinimumZoomScale(forViewportWidth: scrollView.bounds.width)
            let zoomedIn = min(fitWidth * 2, PencilCanvasScrollView.maximumZoomScale)

            if abs(PencilCanvasScrollView.effectiveZoom(forScrollZoom: scrollView.zoomScale) - fitWidth) > 0.06 {
                isTrackingFitWidth = true
                scrollView.setZoomScale(PencilCanvasScrollView.scrollZoom(forEffectiveZoom: fitWidth), animated: true)
                scrollView.centerPageContainer()
                updateRenderScale(for: fitWidth, in: scrollView)
            } else {
                isTrackingFitWidth = false
                scrollView.setZoomScale(PencilCanvasScrollView.scrollZoom(forEffectiveZoom: zoomedIn), animated: true)
                scrollView.centerPageContainer()
                updateRenderScale(for: zoomedIn, in: scrollView)
            }
        }

        func shouldSingleFingerTapReceiveTouch(isInsideObjectsView: Bool, pointInPage: CGPoint) -> Bool {
            if parent.isLassoModeActive {
                return false
            }
            if parent.selectedObjectID != nil, isInsideObjectsView, let pageContainerView {
                if CGRect(origin: .zero, size: PageGeometry.a4Size).contains(pointInPage) || isPointOverSelectedObjectOrToolbar(pointInPage) {
                    // While an object is selected, taps inside page bounds or over handles/toolbar
                    // are handled by PageObjectsOverlayView (controls, handles, inline UITextView, or background tap-to-deselect).
                    return false
                }
            }
            return true
        }

        public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer === singleFingerTapRecognizer {
                let isInsideObjectsView: Bool
                if let objectsView = objectsHostingController?.view, let touchView = touch.view {
                    isInsideObjectsView = touchView.isDescendant(of: objectsView)
                } else {
                    isInsideObjectsView = false
                }
                let pointInPage = pageContainerView.map { pagePoint(fromCanvasPoint: touch.location(in: $0)) } ?? .zero
                return shouldSingleFingerTapReceiveTouch(
                    isInsideObjectsView: isInsideObjectsView,
                    pointInPage: pointInPage
                )
            }
            return true
        }

        @objc func handleSingleFingerTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, !parent.isLassoModeActive, let pageContainerView else { return }
            let locationInPage = pagePoint(fromCanvasPoint: recognizer.location(in: pageContainerView))

            // If an object was selected, tapping empty space deselects it
            if parent.selectedObjectID != nil {
                let hitAnyObject = parent.pageObjects.contains { $0.contains(pagePoint: locationInPage, tolerance: 8.0) }
                if !hitAnyObject {
                    parent.onSelectObject(nil)
                    return
                }
            }

            // Select tapped object if not already selected
            guard !parent.pageObjects.isEmpty else { return }
            let sortedTopDown = parent.pageObjects.sorted { lhs, rhs in
                if lhs.zIndex == rhs.zIndex {
                    return lhs.createdAt > rhs.createdAt
                }
                return lhs.zIndex > rhs.zIndex
            }
            if let hitObject = sortedTopDown.first(where: { $0.contains(pagePoint: locationInPage, tolerance: 8.0) }) {
                parent.onSelectObject(hitObject.id)
            }
        }

        // MARK: - Deliberate Horizontal Drag Page Turning at Any Zoom

        public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            guard parent.selectedObjectID == nil else { return }
            let edgeStates = horizontalEdgeStates(in: scrollView)
            dragStartWasAtLeftEdge = edgeStates.atLeftEdge
            dragStartWasAtRightEdge = edgeStates.atRightEdge
        }

        public func scrollViewWillEndDragging(
            _ scrollView: UIScrollView,
            withVelocity velocity: CGPoint,
            targetContentOffset: UnsafeMutablePointer<CGPoint>
        ) {
            // Never trigger page swipe transitions while an object or table is selected for editing!
            guard parent.selectedObjectID == nil else { return }

            let translation = scrollView.panGestureRecognizer.translation(in: scrollView)
            let horizontalDistance = abs(translation.x)
            let verticalDistance = abs(translation.y)

            // Require a predominantly horizontal gesture (at least 1.5x more horizontal than vertical)
            guard horizontalDistance > verticalDistance * 1.5 else { return }

            let panicSpeedPtPerSec = abs(velocity.x) * 1000.0
            let meetsDistanceThreshold = horizontalDistance >= PencilCanvasScrollView.pageTurnRequiredDragDistance
            let meetsFastFlingThreshold = (horizontalDistance >= 75.0 && panicSpeedPtPerSec >= PencilCanvasScrollView.pageTurnMinimumFlingVelocity)
            guard meetsDistanceThreshold || meetsFastFlingThreshold else { return }

            if translation.x < 0 && dragStartWasAtRightEdge {
                // Dragged right-to-left (Next / New page)
                pendingTransitionSubtype = .fromRight
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onSwipeToNextPage?()
                }
            } else if translation.x > 0 && dragStartWasAtLeftEdge && parent.canGoToPreviousPage {
                // Dragged left-to-right (Previous page)
                pendingTransitionSubtype = .fromLeft
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onSwipeToPreviousPage?()
                }
            }
        }

        private func horizontalEdgeStates(in scrollView: UIScrollView) -> (atLeftEdge: Bool, atRightEdge: Bool) {
            let scaledPageWidth = PageGeometry.a4Width * PencilCanvasScrollView.effectiveZoom(forScrollZoom: scrollView.zoomScale)
            let fitWidthMax = scrollView.bounds.width - (PageGeometry.viewportPadding * 1.5)

            // If the page fits horizontally (including Fit-to-Width mode), it is simultaneously at both horizontal edges
            if scaledPageWidth <= fitWidthMax + 8.0 {
                return (true, true)
            }

            let minOffsetX = -scrollView.contentInset.left
            let maxOffsetX = scrollView.contentSize.width - scrollView.bounds.width + scrollView.contentInset.right
            let edgeTolerance: CGFloat = 20.0

            let atLeft = scrollView.contentOffset.x <= (minOffsetX + edgeTolerance)
            let atRight = scrollView.contentOffset.x >= (maxOffsetX - edgeTolerance)
            return (atLeft, atRight)
        }

        // MARK: - PKCanvasViewDelegate & Scribble-to-Erase

        public func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isProgrammaticDrawingUpdate else { return }

            let currentDrawing = canvasView.drawing
            let priorDrawing = previousDrawingSnapshot

            // Check if exactly one new stroke was added on top of existing strokes
            if parent.isScribbleToEraseEnabled,
               parent.toolState.activeTool != .eraser,
               currentDrawing.strokes.count == priorDrawing.strokes.count + 1,
               !priorDrawing.strokes.isEmpty,
               let latestStroke = currentDrawing.strokes.last {

                let newStrokePoints = samplePoints(from: latestStroke.path).map(pagePoint(fromCanvasPoint:))
                let existingTargets: [ExistingStrokeTarget] = priorDrawing.strokes.enumerated().map { index, stroke in
                    ExistingStrokeTarget(
                        id: index,
                        bounds: pageRect(fromCanvasRect: stroke.renderBounds),
                        samplePoints: samplePoints(from: stroke.path, maxSamples: 24).map(pagePoint(fromCanvasPoint:))
                    )
                }

                let classification = ScribbleClassifier.classify(
                    stroke: StrokeSample(points: newStrokePoints),
                    existingStrokes: existingTargets,
                    isEnabled: parent.isScribbleToEraseEnabled
                )

                if classification.isScribbleErase {
                    let erasedSet = Set(classification.erasedStrokeIDs)
                    let survivingStrokes = priorDrawing.strokes.enumerated().compactMap { index, stroke in
                        erasedSet.contains(index) ? nil : stroke
                    }
                    let postEraseDrawing = PKDrawing(strokes: survivingStrokes)

                    // Apply as a single undoable step so Undo restores the pre-scribble strokes in one tap
                    applyUndoableDrawingReplacement(
                        from: priorDrawing,
                        to: postEraseDrawing,
                        on: canvasView,
                        actionName: "Scribble Erase"
                    )
                    return
                }
            }

            previousDrawingSnapshot = currentDrawing
            parent.onDrawingChanged(pageSpaceData(fromCanvasDrawing: currentDrawing))
            notifyUndoState(for: canvasView)
        }

        /// Canvas drawings live in scaled points; everything saved
        /// or handed out stays in A4 page points.
        private func pageSpaceData(fromCanvasDrawing drawing: PKDrawing) -> Data {
            let inverse = 1.0 / PencilCanvasScrollView.canvasScaleFactor
            return drawing
                .transformed(using: CGAffineTransform(scaleX: inverse, y: inverse))
                .dataRepresentation()
        }

        private func applyUndoableDrawingReplacement(
            from oldDrawing: PKDrawing,
            to newDrawing: PKDrawing,
            on canvasView: PKCanvasView,
            actionName: String
        ) {
            isProgrammaticDrawingUpdate = true
            canvasView.drawing = newDrawing
            previousDrawingSnapshot = newDrawing
            isProgrammaticDrawingUpdate = false

            canvasView.undoManager?.registerUndo(withTarget: self) { coordinator in
                MainActor.assumeIsolated {
                    guard let canvas = coordinator.canvasView else { return }
                    coordinator.applyUndoableDrawingReplacement(
                        from: newDrawing,
                        to: oldDrawing,
                        on: canvas,
                        actionName: actionName
                    )
                }
            }
            canvasView.undoManager?.setActionName(actionName)
            parent.onDrawingChanged(pageSpaceData(fromCanvasDrawing: newDrawing))
            notifyUndoState(for: canvasView)
        }

        private func pagePoint(fromCanvasPoint point: CGPoint) -> CGPoint {
            CGPoint(x: point.x / PencilCanvasScrollView.canvasScaleFactor,
                    y: point.y / PencilCanvasScrollView.canvasScaleFactor)
        }

        private func pageRect(fromCanvasRect rect: CGRect) -> CGRect {
            CGRect(x: rect.origin.x / PencilCanvasScrollView.canvasScaleFactor,
                   y: rect.origin.y / PencilCanvasScrollView.canvasScaleFactor,
                   width: rect.width / PencilCanvasScrollView.canvasScaleFactor,
                   height: rect.height / PencilCanvasScrollView.canvasScaleFactor)
        }

        private func samplePoints(from path: PKStrokePath, maxSamples: Int = 96) -> [CGPoint] {
            let count = path.count
            guard count > 0 else { return [] }
            if count <= maxSamples {
                return (0..<count).map { path[$0].location }
            }
            let strideStep = max(1, count / maxSamples)
            var pts: [CGPoint] = []
            var index = 0
            while index < count {
                pts.append(path[index].location)
                index += strideStep
            }
            if let last = path.last?.location, pts.last != last {
                pts.append(last)
            }
            return pts
        }
    }
}

/// `UIScrollView` subclass that keeps the A4 page centered with comfortable margins at any zoom scale and notifies when the viewport size changes (e.g. rotation or sidebar toggle).
final class CenteringScrollView: UIScrollView {
    weak var pageContainerView: UIView?
    var onViewportSizeChanged: ((CGSize) -> Void)?
    var isTouchOverSelectedObject: ((CGPoint) -> Bool)?
    private var lastReportedViewportSize: CGSize = .zero
    private let workspaceMargin: CGFloat = PageGeometry.viewportPadding

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer, let isTouchOverSelectedObject, let pageContainerView {
            let pointInPage = CGPoint(x: gestureRecognizer.location(in: pageContainerView).x / PencilCanvasScrollView.canvasScaleFactor, y: gestureRecognizer.location(in: pageContainerView).y / PencilCanvasScrollView.canvasScaleFactor)
            if isTouchOverSelectedObject(pointInPage) {
                return false
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        if let pageContainerView, let isTouchOverSelectedObject {
            let pointInPage = CGPoint(x: panGestureRecognizer.location(in: pageContainerView).x / PencilCanvasScrollView.canvasScaleFactor, y: panGestureRecognizer.location(in: pageContainerView).y / PencilCanvasScrollView.canvasScaleFactor)
            if isTouchOverSelectedObject(pointInPage) {
                return false
            }
        }
        return super.touchesShouldCancel(in: view)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        centerPageContainer()
        let currentSize = bounds.size
        if abs(currentSize.width - lastReportedViewportSize.width) > 1.0 ||
           abs(currentSize.height - lastReportedViewportSize.height) > 1.0 {
            lastReportedViewportSize = currentSize
            onViewportSizeChanged?(currentSize)
        }
    }

    func centerPageContainer() {
        guard let pageContainerView else { return }
        let boundsSize = bounds.size
        let frameToCenter = pageContainerView.frame

        let horizontalInset = max(workspaceMargin, (boundsSize.width - frameToCenter.width) * 0.5)
        let verticalInset = max(workspaceMargin, (boundsSize.height - frameToCenter.height) * 0.5)

        contentInset = UIEdgeInsets(
            top: verticalInset,
            left: horizontalInset,
            bottom: verticalInset,
            right: horizontalInset
        )
    }
}

/// Container view for the A4 page that forwards out-of-bounds hit-testing to the interactive `objectsView`
/// (e.g. top-edge rotate handles sticking out above `y = 0`) when an object is selected.
private final class PageContainerView: UIView {
    weak var objectsView: UIView?
    weak var paperView: UIView?
    weak var lassoView: UIView?

    override func layoutSubviews() {
        super.layoutSubviews()
        // Re-pin the transformed SwiftUI layers to the container
        // centre on every layout (rotation, sidebar show/hide) so
        // none can drift or shrink to a stale frame.
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        paperView?.center = centre
        objectsView?.center = centre
        lassoView?.center = centre
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let hit = super.hitTest(point, with: event) {
            return hit
        }
        if let objectsView,
           objectsView.isUserInteractionEnabled,
           !objectsView.isHidden,
           objectsView.alpha > 0.01 {
            let pointInObjects = convert(point, to: objectsView)
            if let hit = objectsView.hitTest(pointInObjects, with: event) {
                return hit
            }
        }
        return nil
    }
}
