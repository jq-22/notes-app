//
//  DrawingToolMenuButton.swift
//  Notes
//
//  Responsibility: Writing-tool buttons for the editor tool row —
//  pen, highlighter, rubber, ruler all visible at once (mockup
//  frame 03). Tap selects; tap the selected tool again for its
//  icon-led options popover (colour dots, three preset size dots,
//  pen − value + stepper / fine slider, opacity droplet;
//  rubber: Object/Pixel + presets).
//  No explanatory text.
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

/// All writing tools visible at once in the editor tool row (mockup
/// frame 03): pen, highlighter, rubber, ruler. Tap a tool to select
/// it; tap the selected tool again to open its icon-led options
/// popover (colour dots, three preset dots, opacity). Selected tool
/// is a small filled ink circle with a paper-colour icon.
public struct DrawingToolButtons: View {
    @Binding var toolState: DrawingToolState
    @Binding var presets: ToolSizePresets
    @Environment(\.colorScheme) private var colorScheme

    @State private var optionsTool: DrawingToolKind?

    public init(toolState: Binding<DrawingToolState>, presets: Binding<ToolSizePresets>) {
        self._toolState = toolState
        self._presets = presets
    }

    public var body: some View {
        HStack(spacing: 2) {
            toolButton(.pen, badge: toolState.penColor.inkDisplayColor(for: colorScheme).opacity(Double(toolState.penOpacity)))
            toolButton(.highlighter, badge: toolState.highlighterColor.inkDisplayColor(for: colorScheme).opacity(Double(max(toolState.highlighterOpacity, 0.5))))
            toolButton(.eraser, badge: nil)

            Button {
                toolState.toggleRuler()
            } label: {
                Image(systemName: "ruler")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(toolState.isRulerActive ? Theme.Ink.onFilled : Theme.Ink.primary)
                    .frame(width: 36, height: 36)
                    .background(toolState.isRulerActive ? Theme.Ink.filled : Color.clear, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Ruler")
            .accessibilityLabel("Ruler")
            .accessibilityAddTraits(toolState.isRulerActive ? .isSelected : [])
        }
    }

    private func toolButton(_ tool: DrawingToolKind, badge: Color?) -> some View {
        let isSelected = toolState.activeTool == tool
        return Button {
            if isSelected {
                optionsTool = tool
            } else {
                toolState.selectTool(tool)
            }
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: tool.systemImageName)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isSelected ? Theme.Ink.onFilled : Theme.Ink.primary)
                    .frame(width: 36, height: 36)
                    .background(isSelected ? Theme.Ink.filled : Color.clear, in: Circle())
                if let badge {
                    Circle()
                        .fill(badge)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(Theme.Ink.paper, lineWidth: 1.5))
                        .offset(x: -1, y: -1)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(isSelected ? "\(tool.displayName) options" : tool.displayName)
        .accessibilityLabel(tool.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .popover(
            isPresented: Binding(
                get: { optionsTool == tool },
                set: { if !$0 { optionsTool = nil } }
            ),
            arrowEdge: .top
        ) {
            Group {
                switch tool {
                case .pen: penOptionsView
                case .highlighter: highlighterOptionsView
                case .eraser: eraserOptionsView
                }
            }
            .frame(width: 230)
            .padding(.vertical, Theme.Spacing.small)
            .presentationCompactAdaptation(.popover)
        }
    }

    // MARK: - Subpage: Pen Options (colour dots, preset dots, opacity)

    private var penOptionsView: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            subpageHeader(title: "Pen")
            colorSwatchesGrid(selected: $toolState.penColor)
            presetSizeRow(tool: .pen, width: toolState.penWidth) { toolState.setPenWidth($0) }
            penWidthStepper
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
        let dotDiameters: [CGFloat] = [7, 11, 16]
        return HStack(spacing: 8) {
            ForEach(Array(sizes.enumerated()), id: \.offset) { index, size in
                let isSelected = selected == index
                Button {
                    select(size)
                } label: {
                    VStack(spacing: 4) {
                        Circle()
                            .fill(isSelected ? Theme.Ink.onFilled : Theme.Ink.primary)
                            .frame(width: dotDiameters[index], height: dotDiameters[index])
                            .frame(height: 18)
                        Text(isSelected ? "\(Self.ptLabel(size)) pt" : " ")
                            .font(.system(size: 9))
                            .foregroundStyle(isSelected ? Theme.Ink.onFilled : Theme.Ink.secondary)
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        isSelected ? Theme.Ink.filled : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(Self.ptLabel(size)) pt")
                .help("\(Self.ptLabel(size)) pt")
            }
        }
    }

    /// − value + pen width: 0.1 pt steps from 0.1 to 2.0, then 1 pt.
    private var penWidthStepper: some View {
        HStack(spacing: Theme.Spacing.small) {
            Button {
                toolState.setPenWidth(DrawingToolState.penWidthSteppingDown(from: toolState.penWidth))
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 36, height: 32)
                    .overlay(Circle().strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(toolState.penWidth <= DrawingToolState.widthRange.lowerBound)
            .opacity(toolState.penWidth <= DrawingToolState.widthRange.lowerBound ? 0.3 : 1)
            .accessibilityLabel("Thinner pen")

            Text("\(Self.ptLabel(toolState.penWidth)) pt")
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .frame(maxWidth: .infinity)

            Button {
                toolState.setPenWidth(DrawingToolState.penWidthSteppingUp(from: toolState.penWidth))
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 36, height: 32)
                    .overlay(Circle().strokeBorder(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(toolState.penWidth >= DrawingToolState.widthRange.upperBound)
            .opacity(toolState.penWidth >= DrawingToolState.widthRange.upperBound ? 0.3 : 1)
            .accessibilityLabel("Thicker pen")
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
            Text(title)
                .font(Theme.Fonts.rowTitle.weight(.semibold))
            Spacer()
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
