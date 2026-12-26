//
//  DrawingToolMenuButton.swift
//  Notes
//
//  Responsibility: Slim monochrome toolbar pill showing the current tool
//  icon and colour dot (Stage 2). Tapping opens the 4-row popover menu:
//    1. Pen >          (selects Pen; '>' opens size, opacity, and colour submenu)
//    2. Highlighter >  (selects Highlighter; '>' opens colour dots, three
//                       preset size dots + fine slider, opacity droplet)
//    3. Rubber >       (selects Rubber/Eraser; '>' opens Object/Pixel +
//                       three preset size dots + fine slider)
//    4. Ruler          (toggles PencilKit's native ruler overlay on/off)
//  Icon-led, no explanatory text.
//  Dependencies: SwiftUI, UIKit, Domain (DrawingToolState, InkColorPreset), DesignSystem (Theme).
//

import PencilKit
import SwiftUI
import UIKit

extension InkColorPreset {
    public var swiftUIColor: Color {
        switch self {
        case .black: return Color(red: 0.08, green: 0.08, blue: 0.08)
        case .white: return Color.white
        case .blue: return Color(uiColor: .systemBlue)
        case .red: return Color(uiColor: .systemRed)
        case .green: return Color(uiColor: .systemGreen)
        case .orange: return Color(uiColor: .systemOrange)
        case .purple: return Color(uiColor: .systemPurple)
        case .yellow: return Color(uiColor: .systemYellow)
        }
    }

    /// Resolves the actual appearance of the ink swatch in the current UI color scheme.
    /// In Light Mode: `.black` draws as dark ink on white paper, `.white` draws as light ink.
    /// In Dark Mode: PencilKit dynamically inverts monochrome ink so handwriting remains legible on dark paper.
    /// Therefore, in Dark Mode `.black` draws as white (primary ink), and `.white` draws as black.
    /// By dynamically matching `colorScheme`, the UI swatches and toolbar indicator accurately
    /// represent what the Apple Pencil will draw on the canvas, eliminating user confusion.
    public func inkDisplayColor(for colorScheme: ColorScheme) -> Color {
        switch self {
        case .black:
            return colorScheme == .dark ? Color.white : Color(red: 0.08, green: 0.08, blue: 0.08)
        case .white:
            return colorScheme == .dark ? Color(red: 0.08, green: 0.08, blue: 0.08) : Color.white
        case .blue: return Color(uiColor: .systemBlue)
        case .red: return Color(uiColor: .systemRed)
        case .green: return Color(uiColor: .systemGreen)
        case .orange: return Color(uiColor: .systemOrange)
        case .purple: return Color(uiColor: .systemPurple)
        case .yellow: return Color(uiColor: .systemYellow)
        }
    }

    /// User-facing name matching the visual color drawn in the current color scheme.
    public func inkDisplayName(for colorScheme: ColorScheme) -> String {
        switch self {
        case .black:
            return colorScheme == .dark ? "White (Adaptive)" : "Black"
        case .white:
            return colorScheme == .dark ? "Black" : "White"
        case .blue: return "Blue"
        case .red: return "Red"
        case .green: return "Green"
        case .orange: return "Orange"
        case .purple: return "Purple"
        case .yellow: return "Yellow"
        }
    }

    /// Resolves the preset to a concrete colour for non-PencilKit rendering
    /// (shapes, tables, text, PDF export) in the given colour scheme.
    /// The monochrome presets are adaptive: `.black` is near-black on light
    /// paper and near-white on dark paper, and `.white` is the inverse.
    /// Defaults to `.light`, which is what PDF export (white page) needs.
    public func uiColor(opacity: CGFloat, colorScheme: ColorScheme = .light) -> UIColor {
        let base: UIColor
        switch self {
        case .black:
            base = colorScheme == .dark
                ? UIColor(red: 0.98, green: 0.98, blue: 0.98, alpha: 1.0)
                : UIColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 1.0)
        case .white:
            base = colorScheme == .dark
                ? UIColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 1.0)
                : UIColor(red: 0.98, green: 0.98, blue: 0.98, alpha: 1.0)
        case .blue: base = .systemBlue
        case .red: base = .systemRed
        case .green: base = .systemGreen
        case .orange: base = .systemOrange
        case .purple: base = .systemPurple
        case .yellow: base = .systemYellow
        }
        return base.withAlphaComponent(opacity)
    }

    /// Colour to hand to PencilKit (`PKInkingTool` / `PKInk`).
    /// PencilKit automatically inverts *exact* black and white ink between
    /// Light and Dark Mode, so the adaptive monochrome presets must use
    /// `UIColor.black` / `UIColor.white` — a near-black such as RGB 0.08 is
    /// treated as a fixed colour and stays near-invisible on dark paper.
    public func pencilKitInkColor(opacity: CGFloat) -> UIColor {
        switch self {
        case .black: return UIColor.black.withAlphaComponent(opacity)
        case .white: return UIColor.white.withAlphaComponent(opacity)
        default: return uiColor(opacity: opacity)
        }
    }

    /// Maps a stored stroke colour to PencilKit's adaptive monochrome ink.
    /// Strokes saved by older versions used fixed near-black (0.08) /
    /// near-white (0.98), which PencilKit does not invert; snapping those
    /// to exact black/white restores Dark Mode legibility. Chromatic and
    /// mid-tone colours are returned unchanged.
    public static func adaptivePencilKitColor(for color: UIColor) -> UIColor {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return color
        }
        let spread = max(red, green, blue) - min(red, green, blue)
        guard spread <= 0.02 else { return color }
        if max(red, green, blue) <= 0.15 {
            return UIColor.black.withAlphaComponent(alpha)
        }
        if min(red, green, blue) >= 0.85 {
            return UIColor.white.withAlphaComponent(alpha)
        }
        return color
    }
}

extension PKDrawing {
    /// Copy with legacy near-black/near-white stroke colours snapped to
    /// exact black/white so PencilKit inverts them in Dark Mode.
    /// Returns `self` unchanged when no stroke needs snapping.
    public func withAdaptiveMonochromeInk() -> PKDrawing {
        var changed = false
        let mapped = strokes.map { stroke -> PKStroke in
            let adapted = InkColorPreset.adaptivePencilKitColor(for: stroke.ink.color)
            guard adapted != stroke.ink.color else { return stroke }
            changed = true
            var copy = stroke
            copy.ink = PKInk(stroke.ink.inkType, color: adapted)
            return copy
        }
        return changed ? PKDrawing(strokes: mapped) : self
    }
}

public struct DrawingToolMenuButton: View {
    @Binding var toolState: DrawingToolState
    @Binding var presets: ToolSizePresets
    @Environment(\.colorScheme) private var colorScheme

    @State private var isPopoverPresented = false
    @State private var subpage: Subpage = .root

    private enum Subpage: Equatable {
        case root
        case penOptions
        case highlighterOptions
        case eraserOptions
    }

    public init(toolState: Binding<DrawingToolState>, presets: Binding<ToolSizePresets>) {
        self._toolState = toolState
        self._presets = presets
    }

    private var activeIndicatorColor: Color {
        switch toolState.activeTool {
        case .pen:
            return toolState.penColor.inkDisplayColor(for: colorScheme).opacity(Double(toolState.penOpacity))
        case .highlighter:
            return toolState.highlighterColor.inkDisplayColor(for: colorScheme).opacity(Double(max(toolState.highlighterOpacity, 0.5)))
        case .eraser:
            return .secondary
        }
    }

    public var body: some View {
        Button {
            subpage = .root
            isPopoverPresented.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: toolState.activeTool.systemImageName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.Ink.primary)

                Circle()
                    .fill(activeIndicatorColor)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(Theme.Ink.primary.opacity(0.35), lineWidth: 1.0))

                if toolState.isRulerActive {
                    Image(systemName: "ruler")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.Ink.primary)
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Theme.Ink.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Theme.Ink.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth))
        }
        .buttonStyle(.plain)
        .help("Drawing Tools (\(toolState.activeTool.displayName))")
        .popover(isPresented: $isPopoverPresented, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 0) {
                switch subpage {
                case .root:
                    rootMenuView
                case .penOptions:
                    penOptionsView
                case .highlighterOptions:
                    highlighterOptionsView
                case .eraserOptions:
                    eraserOptionsView
                }
            }
            .frame(width: 195)
            .padding(.vertical, 6)
            .presentationCompactAdaptation(.popover)
        }
    }

    // MARK: - Root 4-Row Menu (Pen >, Highlighter >, Rubber >, Ruler)

    private var rootMenuView: some View {
        VStack(alignment: .leading, spacing: 2) {
            toolRow(
                title: "Pen",
                icon: DrawingToolKind.pen.systemImageName,
                isSelected: toolState.activeTool == .pen,
                colorBadge: toolState.penColor.inkDisplayColor(for: colorScheme).opacity(Double(toolState.penOpacity)),
                selectAction: {
                    toolState.selectTool(.pen)
                },
                detailAction: {
                    toolState.selectTool(.pen)
                    withAnimation(.easeInOut(duration: 0.15)) {
                        subpage = .penOptions
                    }
                }
            )

            Divider().padding(.horizontal, Theme.Spacing.medium)

            toolRow(
                title: "Highlighter",
                icon: DrawingToolKind.highlighter.systemImageName,
                isSelected: toolState.activeTool == .highlighter,
                colorBadge: toolState.highlighterColor.inkDisplayColor(for: colorScheme).opacity(Double(max(toolState.highlighterOpacity, 0.5))),
                selectAction: {
                    toolState.selectTool(.highlighter)
                },
                detailAction: {
                    toolState.selectTool(.highlighter)
                    withAnimation(.easeInOut(duration: 0.15)) {
                        subpage = .highlighterOptions
                    }
                }
            )

            Divider().padding(.horizontal, Theme.Spacing.medium)

            toolRow(
                title: "Rubber",
                icon: DrawingToolKind.eraser.systemImageName,
                isSelected: toolState.activeTool == .eraser,
                colorBadge: nil,
                selectAction: {
                    toolState.selectTool(.eraser)
                },
                detailAction: {
                    toolState.selectTool(.eraser)
                    withAnimation(.easeInOut(duration: 0.15)) {
                        subpage = .eraserOptions
                    }
                }
            )

            Divider().padding(.horizontal, Theme.Spacing.medium)

            // Row 4: Ruler toggle
            Button {
                toolState.toggleRuler()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "ruler")
                        .font(.subheadline)
                        .frame(width: 18)
                        .foregroundStyle(Theme.Ink.primary)
                    Text("Ruler")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Spacer()
                    if toolState.isRulerActive {
                        Image(systemName: "checkmark")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.Ink.primary)
                    }
                }
                .padding(.horizontal, Theme.Spacing.small)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func toolRow(
        title: String,
        icon: String,
        isSelected: Bool,
        colorBadge: Color?,
        selectAction: @escaping () -> Void,
        detailAction: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 0) {
            Button(action: selectAction) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.subheadline)
                        .frame(width: 18)
                        .foregroundStyle(Theme.Ink.primary)
                    Text(title)
                        .font(isSelected ? .subheadline.weight(.semibold) : .subheadline)
                        .foregroundStyle(.primary)
                    if let colorBadge {
                        Circle()
                            .fill(colorBadge)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 0.5))
                    }
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.Ink.primary)
                    }
                }
                .padding(.leading, Theme.Spacing.small)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: detailAction) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Configure \(title) options")
        }
    }

    // MARK: - Subpage: Pen Options (colour dots, preset dots, opacity)

    private var penOptionsView: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            subpageHeader(title: "Pen")
            colorSwatchesGrid(selected: $toolState.penColor)
            presetSizeRow(tool: .pen, width: toolState.penWidth) { toolState.setPenWidth($0) }
            fineSizeSlider(
                value: Binding(get: { toolState.penWidth }, set: { toolState.setPenWidth($0) }),
                range: DrawingToolState.widthRange,
                step: 0.5
            )
            opacityRow(
                value: Binding(get: { toolState.penOpacity }, set: { toolState.setPenOpacity($0) })
            )
        }
        .padding(.horizontal, Theme.Spacing.medium)
        .padding(.bottom, Theme.Spacing.small)
    }

    // MARK: - Subpage: Highlighter Options

    private var highlighterOptionsView: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            subpageHeader(title: "Highlighter")
            colorSwatchesGrid(selected: $toolState.highlighterColor)
            presetSizeRow(tool: .highlighter, width: toolState.highlighterWidth) {
                toolState.setHighlighterWidth($0)
            }
            fineSizeSlider(
                value: Binding(
                    get: { toolState.highlighterWidth },
                    set: { toolState.setHighlighterWidth($0) }
                ),
                range: DrawingToolState.highlighterWidthRange,
                step: 1.0
            )
            opacityRow(
                value: Binding(
                    get: { toolState.highlighterOpacity },
                    set: { toolState.setHighlighterOpacity($0) }
                )
            )
        }
        .padding(.horizontal, Theme.Spacing.medium)
        .padding(.bottom, Theme.Spacing.small)
    }

    // MARK: - Subpage: Rubber Options (Object/Pixel + preset dots)

    private var eraserOptionsView: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            subpageHeader(title: "Rubber")

            Picker("Rubber Mode", selection: $toolState.eraserMode) {
                Text("Object").tag(EraserMode.object)
                Text("Pixel").tag(EraserMode.pixel)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            presetSizeRow(tool: .eraser, width: toolState.eraserWidth) {
                toolState.setEraserWidth($0)
                if toolState.eraserMode == .object {
                    toolState.eraserMode = .pixel
                }
            }
            fineSizeSlider(
                value: Binding(get: { toolState.eraserWidth }, set: { toolState.setEraserWidth($0) }),
                range: DrawingToolState.eraserWidthRange,
                step: 1.0
            )
        }
        .padding(.horizontal, Theme.Spacing.medium)
        .padding(.bottom, Theme.Spacing.small)
    }

    // MARK: - Preset dots / sliders (icon-led, no explanatory text)

    /// Three preset size dots; the selected one is ringed with its pt
    /// value tiny underneath. Values are edited in Settings.
    private func presetSizeRow(
        tool: DrawingToolKind,
        width: CGFloat,
        select: @escaping (CGFloat) -> Void
    ) -> some View {
        let sizes = presets.sizes(for: tool)
        let selected = presets.selectedIndex(for: tool, width: width)
        let dotDiameters: [CGFloat] = [8, 13, 19]
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(sizes.enumerated()), id: \.offset) { index, size in
                Button {
                    select(size)
                } label: {
                    VStack(spacing: 3) {
                        ZStack {
                            if selected == index {
                                Circle()
                                    .stroke(Theme.Ink.primary, lineWidth: 1.5)
                                    .frame(width: 30, height: 30)
                            }
                            Circle()
                                .fill(Theme.Ink.primary)
                                .frame(width: dotDiameters[index], height: dotDiameters[index])
                        }
                        .frame(width: 32, height: 32)
                        Text(selected == index ? "\(Self.ptLabel(size)) pt" : " ")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.Ink.secondary)
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(Self.ptLabel(size)) pt")
                .help("\(Self.ptLabel(size)) pt")
            }
        }
    }

    private func fineSizeSlider(
        value: Binding<CGFloat>,
        range: ClosedRange<CGFloat>,
        step: CGFloat
    ) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            Slider(value: value, in: range, step: step)
                .tint(Theme.Ink.primary)
            Text("\(Self.ptLabel(value.wrappedValue)) pt")
                .font(.system(size: 10))
                .foregroundStyle(Theme.Ink.secondary)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func opacityRow(value: Binding<CGFloat>) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "drop.fill")
                .font(.system(size: 11))
                .foregroundStyle(Theme.Ink.secondary)
                .accessibilityLabel("Opacity")
            Slider(value: value, in: DrawingToolState.opacityRange, step: 0.05)
                .tint(Theme.Ink.primary)
            Text("\(Int((value.wrappedValue * 100).rounded()))%")
                .font(.system(size: 10))
                .foregroundStyle(Theme.Ink.secondary)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }

    private static func ptLabel(_ value: CGFloat) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    // MARK: - Shared Subpage Helpers

    private func subpageHeader(title: String) -> some View {
        HStack {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    subpage = .root
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("Tools")
                }
                .font(Theme.Fonts.rowSubtitle.weight(.semibold))
            }
            Spacer()
            Text(title)
                .font(Theme.Fonts.rowTitle.weight(.semibold))
            Spacer()
            // Balance header layout
            Color.clear.frame(width: 44, height: 1)
        }
        .padding(.top, 4)
    }

    private func colorSwatchesGrid(selected: Binding<InkColorPreset>) -> some View {
        HStack(spacing: 5) {
            ForEach(InkColorPreset.allCases) { preset in
                Button {
                    selected.wrappedValue = preset
                } label: {
                    ZStack {
                        Circle()
                            .fill(preset.inkDisplayColor(for: colorScheme))
                            .frame(width: 17, height: 17)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary.opacity(0.35), lineWidth: 1)
                            )
                        if selected.wrappedValue == preset {
                            Circle()
                                .stroke(Theme.Ink.primary, lineWidth: 2)
                                .frame(width: 21, height: 21)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help(preset.inkDisplayName(for: colorScheme))
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 2)
    }
}
