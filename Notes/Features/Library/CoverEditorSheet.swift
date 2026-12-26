//
//  CoverEditorSheet.swift
//  Notes
//
//  Responsibility: Drawable front-cover editor — large cover preview
//  (style art + PencilKit ink + printed name), colour dots, three pen
//  sizes, rubber, undo, clear, cover-style picker and rename. Done
//  saves through LibraryViewModel; Cancel discards. Also hosts the
//  fixed cover drawing coordinate space and the cached renderer the
//  library grid uses for saved cover ink.
//  Dependencies: SwiftUI, PencilKit, UIKit, Domain, DesignSystem,
//  LibraryViewModel, NotebookCoverArt / NotebookCoverTitleView
//  (LibraryHomeView.swift).
//

import Observation
import PencilKit
import SwiftUI
import UIKit

/// Fixed coordinate space cover ink is drawn and stored in, whatever
/// size the cover is displayed at. 576×800 matches the cover aspect
/// ratio (0.72) exactly, so scaling to any cover is uniform.
enum NotebookCoverDrawingSpace {
    static let size = CGSize(width: 576, height: 800)
    static var rect: CGRect { CGRect(origin: .zero, size: size) }
}

/// Saved cover ink rendered over the cover art (under the printed
/// name). Adaptive monochrome ink is snapped to exact black/white
/// and rasterised in the current colour scheme, so it inverts in
/// Dark Mode like page ink. Renders are cached per drawing, scheme
/// and display-width bucket so grid scrolling stays cheap.
struct NotebookCoverDrawingView: View {
    let data: Data?

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        GeometryReader { geo in
            if let image = renderedImage(forCoverWidth: geo.size.width) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .allowsHitTesting(false)
    }

    private func renderedImage(forCoverWidth width: CGFloat) -> UIImage? {
        guard let data, !data.isEmpty, width > 0 else { return nil }
        // Bucket the width so small layout changes reuse a render.
        let bucket = max(1, Int((width / 40).rounded()))
        let isDark = colorScheme == .dark
        let key = "\(data.count):\(data.hashValue):\(isDark):\(bucket)" as NSString
        if let cached = Self.cache.object(forKey: key) {
            return cached
        }
        guard let drawing = try? PKDrawing(data: data), !drawing.strokes.isEmpty else {
            return nil
        }
        let bucketWidth = CGFloat(bucket) * 40
        let scale = min(max(displayScale * bucketWidth / NotebookCoverDrawingSpace.size.width, 0.1), 4)
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        var image: UIImage?
        traits.performAsCurrent {
            image = drawing.withAdaptiveMonochromeInk()
                .image(from: NotebookCoverDrawingSpace.rect, scale: scale)
        }
        if let image {
            Self.cache.setObject(image, forKey: key)
        }
        return image
    }
}

/// Owns the cover editor's canvas so the sheet can undo, clear and
/// read the finished drawing without reaching into the representable.
@MainActor
@Observable
final class CoverCanvasController {
    private(set) var canUndo = false
    private(set) var hasInk = false

    private let initialDrawingData: Data?
    private weak var canvasView: PKCanvasView?

    init(initialDrawingData: Data?) {
        self.initialDrawingData = initialDrawingData
        self.hasInk = !(initialDrawingData?.isEmpty ?? true)
    }

    func attach(_ canvasView: PKCanvasView) {
        self.canvasView = canvasView
        if let initialDrawingData,
           let drawing = try? PKDrawing(data: initialDrawingData) {
            canvasView.drawing = drawing.withAdaptiveMonochromeInk()
        }
        refreshState()
    }

    /// Finished cover ink, or nil when the cover is blank.
    var drawingData: Data? {
        guard let canvasView, !canvasView.drawing.strokes.isEmpty else { return nil }
        return canvasView.drawing.dataRepresentation()
    }

    func undo() {
        canvasView?.undoManager?.undo()
        refreshState()
    }

    func clear() {
        guard let canvasView, !canvasView.drawing.strokes.isEmpty else { return }
        let previous = canvasView.drawing
        canvasView.undoManager?.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated {
                controller.canvasView?.drawing = previous
                controller.refreshState()
            }
        }
        canvasView.drawing = PKDrawing()
        refreshState()
    }

    func refreshState() {
        canUndo = canvasView?.undoManager?.canUndo ?? false
        hasInk = !(canvasView?.drawing.strokes.isEmpty ?? true)
    }
}

/// PencilKit canvas locked to the fixed cover coordinate space: the
/// canvas bounds are always 576×800 and a transform scales it to the
/// preview, so stroke coordinates and widths are display-independent.
private struct CoverCanvasView: UIViewRepresentable {
    let controller: CoverCanvasController
    let color: InkColorPreset
    let penWidth: CGFloat
    let isEraser: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> CoverCanvasContainerView {
        let container = CoverCanvasContainerView()
        container.canvasView.delegate = context.coordinator
        controller.attach(container.canvasView)
        context.coordinator.applyTool(color: color, penWidth: penWidth, isEraser: isEraser, to: container.canvasView)
        return container
    }

    func updateUIView(_ container: CoverCanvasContainerView, context: Context) {
        context.coordinator.applyTool(color: color, penWidth: penWidth, isEraser: isEraser, to: container.canvasView)
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        private weak var controller: CoverCanvasController?
        private var lastColor: InkColorPreset?
        private var lastPenWidth: CGFloat?
        private var lastIsEraser: Bool?

        init(controller: CoverCanvasController) {
            self.controller = controller
        }

        func applyTool(color: InkColorPreset, penWidth: CGFloat, isEraser: Bool, to canvasView: PKCanvasView) {
            guard color != lastColor || penWidth != lastPenWidth || isEraser != lastIsEraser else { return }
            lastColor = color
            lastPenWidth = penWidth
            lastIsEraser = isEraser
            if isEraser {
                canvasView.tool = PKEraserTool(.vector)
            } else {
                canvasView.tool = PKInkingTool(
                    .monoline,
                    color: color.pencilKitInkColor(opacity: 1),
                    width: penWidth
                )
            }
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            controller?.refreshState()
        }
    }
}

private final class CoverCanvasContainerView: UIView {
    let canvasView = PKCanvasView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.isScrollEnabled = false
        canvasView.isRulerActive = false
        // Finger or Pencil: the cover is a quick doodle surface.
        canvasView.drawingPolicy = .anyInput
        addSubview(canvasView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let space = NotebookCoverDrawingSpace.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        let scale = min(bounds.width / space.width, bounds.height / space.height)
        canvasView.bounds = CGRect(origin: .zero, size: space)
        canvasView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        canvasView.transform = CGAffineTransform(scaleX: scale, y: scale)
        // The transform shrinks the canvas on screen; raise the
        // raster scale by the inverse so ink stays crisp.
        let screenScale = window?.screen.scale ?? UIScreen.main.scale
        let contentScale = screenScale / scale
        if abs(canvasView.contentScaleFactor - contentScale) > 0.01 {
            canvasView.contentScaleFactor = contentScale
        }
    }
}

/// Drawable front-cover editor. Wired from the library cover menu
/// (and the sidebar) with exactly this initialiser.
public struct CoverEditorSheet: View {
    private let viewModel: LibraryViewModel
    private let notebook: Notebook

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var title: String
    @State private var style: NotebookCoverStyle
    @State private var color: InkColorPreset = .black
    @State private var penWidth: CGFloat = 6
    @State private var isEraser = false
    @State private var controller: CoverCanvasController

    /// Pen sizes in cover coordinates (576 wide): fine / medium / bold
    /// once scaled down to a library-grid cover.
    private static let penSizes: [CGFloat] = [3, 6, 12]

    public init(viewModel: LibraryViewModel, notebook: Notebook) {
        self.viewModel = viewModel
        self.notebook = notebook
        self._title = State(initialValue: notebook.title)
        self._style = State(initialValue: notebook.coverStyle)
        self._controller = State(
            initialValue: CoverCanvasController(initialDrawingData: notebook.coverDrawingData)
        )
    }

    public var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: Theme.Spacing.large) {
                header
                if geo.size.width >= 680 {
                    HStack(alignment: .top, spacing: Theme.Spacing.xLarge) {
                        coverPreview
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        controls(styleColumns: 3)
                            .frame(width: 264)
                    }
                } else {
                    coverPreview
                        .frame(maxWidth: .infinity, maxHeight: 380)
                    controls(styleColumns: 6)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.Spacing.xLarge)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Theme.Ink.paper)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        // Done saves, Cancel discards: no swipe-away losing ink.
        .interactiveDismissDisabled()
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .foregroundStyle(Theme.Ink.primary)
            Spacer()
            Button(action: save) {
                Text("Done")
                    .font(.headline)
                    .padding(.horizontal, Theme.Spacing.large)
                    .padding(.vertical, Theme.Spacing.small)
                    .background(Theme.Ink.filled, in: Capsule())
                    .foregroundStyle(Theme.Ink.onFilled)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Cover preview

    private var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? notebook.title : trimmed
    }

    private var coverPreview: some View {
        ZStack {
            NotebookCoverArt(style: style)
            CoverCanvasView(controller: controller, color: color, penWidth: penWidth, isEraser: isEraser)
            // Printed name stays on top so it remains readable.
            NotebookCoverTitleView(title: displayTitle)
        }
        .aspectRatio(Theme.Metrics.coverAspectRatio, contentMode: .fit)
        .background(Theme.Ink.surface.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Metrics.coverCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Metrics.coverCornerRadius)
                .stroke(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth)
        )
    }

    // MARK: - Controls

    private func controls(styleColumns: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.large) {
            TextField("Notebook Title", text: $title)
                .textFieldStyle(.plain)
                .font(.body)
                .padding(Theme.Spacing.medium)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Metrics.controlCornerRadius)
                        .stroke(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth)
                )
                .submitLabel(.done)
                .accessibilityLabel("Notebook title")

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.medium), count: styleColumns),
                spacing: Theme.Spacing.medium
            ) {
                ForEach(NotebookCoverStyle.allCases) { coverStyle in
                    styleOption(coverStyle)
                }
            }

            HStack(spacing: 6) {
                ForEach(InkColorPreset.allCases) { preset in
                    colorDot(preset)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: Theme.Spacing.small) {
                ForEach(Array(Self.penSizes.enumerated()), id: \.offset) { index, size in
                    sizeDot(size, diameter: ([8, 13, 19] as [CGFloat])[index])
                }
                Spacer()
                toolButton(
                    systemImage: "eraser.fill",
                    label: "Rubber",
                    isSelected: isEraser
                ) {
                    isEraser.toggle()
                }
                toolButton(
                    systemImage: "arrow.uturn.backward",
                    label: "Undo",
                    isSelected: false,
                    isEnabled: controller.canUndo
                ) {
                    controller.undo()
                }
                toolButton(
                    systemImage: "trash",
                    label: "Clear",
                    isSelected: false,
                    isEnabled: controller.hasInk
                ) {
                    controller.clear()
                }
            }
        }
    }

    private func styleOption(_ coverStyle: NotebookCoverStyle) -> some View {
        let isSelected = style == coverStyle
        return Button {
            style = coverStyle
        } label: {
            NotebookCoverArt(style: coverStyle)
                .aspectRatio(Theme.Metrics.coverAspectRatio, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(Theme.Ink.surface.opacity(0.65))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Metrics.coverCornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Metrics.coverCornerRadius)
                        .stroke(isSelected ? Theme.Ink.primary : Theme.Ink.hairline,
                                lineWidth: isSelected ? 2 : Theme.Metrics.hairlineWidth)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(coverStyle.displayName) cover")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func colorDot(_ preset: InkColorPreset) -> some View {
        let isSelected = color == preset && !isEraser
        return Button {
            color = preset
            isEraser = false
        } label: {
            ZStack {
                Circle()
                    .fill(preset.inkDisplayColor(for: colorScheme))
                    .frame(width: 22, height: 22)
                    .overlay(Circle().stroke(Color.primary.opacity(0.35), lineWidth: 1))
                if isSelected {
                    Circle()
                        .stroke(Theme.Ink.primary, lineWidth: 2)
                        .frame(width: 28, height: 28)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.inkDisplayName(for: colorScheme))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func sizeDot(_ size: CGFloat, diameter: CGFloat) -> some View {
        let isSelected = penWidth == size && !isEraser
        return Button {
            penWidth = size
            isEraser = false
        } label: {
            Circle()
                .fill(isSelected ? Theme.Ink.onFilled : Theme.Ink.primary)
                .frame(width: diameter, height: diameter)
                .frame(width: 40, height: 40)
                .background(
                    isSelected ? Theme.Ink.filled : Color.clear,
                    in: Circle()
                )
                .overlay(
                    Circle().strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pen size \(Int(size))")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func toolButton(
        systemImage: String,
        label: String,
        isSelected: Bool,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isSelected ? Theme.Ink.onFilled : Theme.Ink.primary)
                .frame(width: 40, height: 40)
                .background(isSelected ? Theme.Ink.filled : Color.clear, in: Circle())
                .overlay(
                    Circle().strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.3)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Save

    private func save() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != notebook.title {
            viewModel.renameNotebook(id: notebook.id, to: trimmed)
        }
        if style != notebook.coverStyle {
            viewModel.setNotebookCoverStyle(id: notebook.id, to: style)
        }
        let drawingData = controller.drawingData
        if drawingData != notebook.coverDrawingData {
            viewModel.setNotebookCoverDrawing(id: notebook.id, data: drawingData)
        }
        dismiss()
    }
}
