//
//  DrawingToolState.swift
//  Notes
//
//  Responsibility: Pure value model representing the user's selected drawing tool (Pen, Highlighter, Rubber/Eraser, Ruler toggle), tool parameters (colour, width, opacity, eraser mode), Apple Pencil double-tap switching, and input policy (Pencil-only vs Draw with Finger).
//  Dependencies: Foundation, CoreGraphics (imports no UIKit/SwiftUI/PencilKit).
//  Errors: Clamps stroke widths and opacities to valid ranges.
//  Tested in: NotesTests/Domain/DrawingToolStateTests.swift
//

import CoreGraphics
import Foundation

/// Active primary tool in the editor.
public enum DrawingToolKind: String, Codable, CaseIterable, Equatable, Sendable {
    case pen
    case highlighter
    case eraser

    public var displayName: String {
        switch self {
        case .pen: return "Pen"
        case .highlighter: return "Highlighter"
        case .eraser: return "Rubber"
        }
    }

    public var systemImageName: String {
        switch self {
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser.fill"
        }
    }
}

/// Eraser mode: whole-stroke ("Object") vs pixel ("Bitmap") with adjustable width.
public enum EraserMode: String, Codable, CaseIterable, Equatable, Sendable {
    case object
    case pixel

    public var displayName: String {
        switch self {
        case .object: return "Object (Whole Stroke)"
        case .pixel: return "Pixel"
        }
    }
}

/// Ink colour presets. PencilKit dynamically inverts monochrome ink across Light and Dark mode to ensure
/// handwriting contrast against the paper background (`.black` adapts to white on dark paper, `.white` adapts to black).
/// The UI swatches dynamically reflect this visual reality (`inkDisplayColor(for:)`) to prevent user confusion.
public enum InkColorPreset: String, Codable, CaseIterable, Identifiable, Equatable, Sendable {
    case black
    case white
    case blue
    case red
    case green
    case orange
    case purple
    case yellow

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .black: return "Black"
        case .white: return "White"
        case .blue: return "Blue"
        case .red: return "Red"
        case .green: return "Green"
        case .orange: return "Orange"
        case .purple: return "Purple"
        case .yellow: return "Yellow"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if raw == "primary" {
            self = .black
        } else if let value = InkColorPreset(rawValue: raw) {
            self = value
        } else {
            self = .black
        }
    }
}

/// Complete, testable state for the custom 4-tool menu (Pen, Highlighter, Rubber, Ruler) and input policy.
public struct DrawingToolState: Codable, Equatable, Sendable {
    public var activeTool: DrawingToolKind
    /// Remembers the last inking tool (`.pen` or `.highlighter`) so Apple Pencil double-tap can toggle to `.eraser` and back.
    public private(set) var previousInkingTool: DrawingToolKind

    // Pen settings
    public var penColor: InkColorPreset
    public var penWidth: CGFloat
    public var penOpacity: CGFloat

    // Highlighter settings
    public var highlighterColor: InkColorPreset
    public var highlighterWidth: CGFloat
    public var highlighterOpacity: CGFloat

    // Rubber (Eraser) settings
    public var eraserMode: EraserMode
    public var eraserWidth: CGFloat

    // Ruler overlay toggle (independent of active tool)
    public var isRulerActive: Bool

    /// Pen width range. Allowed widths step by 0.1 pt from 0.1 to
    /// 2.0 pt, then by 1 pt above 2.0 (see `snappedPenWidth`).
    public static let widthRange: ClosedRange<CGFloat> = 0.1...24.0
    public static let highlighterWidthRange: ClosedRange<CGFloat> = 6.0...40.0
    public static let eraserWidthRange: ClosedRange<CGFloat> = 4.0...48.0
    public static let opacityRange: ClosedRange<CGFloat> = 0.15...1.0

    public init(
        activeTool: DrawingToolKind = .pen,
        previousInkingTool: DrawingToolKind = .pen,
        penColor: InkColorPreset = .black,
        penWidth: CGFloat = 3.0,
        penOpacity: CGFloat = 1.0,
        highlighterColor: InkColorPreset = .yellow,
        highlighterWidth: CGFloat = 18.0,
        highlighterOpacity: CGFloat = 0.45,
        eraserMode: EraserMode = .object,
        eraserWidth: CGFloat = 16.0,
        isRulerActive: Bool = false
    ) {
        self.activeTool = activeTool
        self.previousInkingTool = (previousInkingTool == .eraser) ? .pen : previousInkingTool
        self.penColor = penColor
        self.penWidth = Self.snappedPenWidth(penWidth)
        self.penOpacity = Self.clamp(penOpacity, to: Self.opacityRange)
        self.highlighterColor = highlighterColor
        self.highlighterWidth = Self.clamp(highlighterWidth, to: Self.highlighterWidthRange)
        self.highlighterOpacity = Self.clamp(highlighterOpacity, to: Self.opacityRange)
        self.eraserMode = eraserMode
        self.eraserWidth = Self.clamp(eraserWidth, to: Self.eraserWidthRange)
        self.isRulerActive = isRulerActive
    }

    private enum CodingKeys: String, CodingKey {
        case activeTool, previousInkingTool, penColor, penWidth, penOpacity
        case highlighterColor, highlighterWidth, highlighterOpacity
        case eraserMode, eraserWidth, isRulerActive
    }

    /// Tolerant decoding through the memberwise init, so stored widths
    /// are clamped/snapped to current ranges (e.g. a pen width saved
    /// before 0.1 pt stepping) and missing fields take defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            activeTool: try container.decodeIfPresent(DrawingToolKind.self, forKey: .activeTool) ?? .pen,
            previousInkingTool: try container.decodeIfPresent(DrawingToolKind.self, forKey: .previousInkingTool) ?? .pen,
            penColor: try container.decodeIfPresent(InkColorPreset.self, forKey: .penColor) ?? .black,
            penWidth: try container.decodeIfPresent(CGFloat.self, forKey: .penWidth) ?? 3.0,
            penOpacity: try container.decodeIfPresent(CGFloat.self, forKey: .penOpacity) ?? 1.0,
            highlighterColor: try container.decodeIfPresent(InkColorPreset.self, forKey: .highlighterColor) ?? .yellow,
            highlighterWidth: try container.decodeIfPresent(CGFloat.self, forKey: .highlighterWidth) ?? 18.0,
            highlighterOpacity: try container.decodeIfPresent(CGFloat.self, forKey: .highlighterOpacity) ?? 0.45,
            eraserMode: try container.decodeIfPresent(EraserMode.self, forKey: .eraserMode) ?? .object,
            eraserWidth: try container.decodeIfPresent(CGFloat.self, forKey: .eraserWidth) ?? 16.0,
            isRulerActive: try container.decodeIfPresent(Bool.self, forKey: .isRulerActive) ?? false
        )
    }

    /// Selects a tool and records `previousInkingTool` whenever `.pen` or `.highlighter` is chosen.
    public mutating func selectTool(_ tool: DrawingToolKind) {
        if activeTool != .eraser {
            previousInkingTool = activeTool
        }
        activeTool = tool
        if tool != .eraser {
            previousInkingTool = tool
        }
    }

    /// Handles the Apple Pencil double-tap action:
    /// - If currently using Pen or Highlighter, switches to Rubber (Eraser).
    /// - If already using Rubber, switches back to the previous inking tool (Pen or Highlighter).
    public mutating func handlePencilDoubleTapToggleEraser() {
        if activeTool == .eraser {
            activeTool = previousInkingTool
        } else {
            previousInkingTool = activeTool
            activeTool = .eraser
        }
    }

    public mutating func toggleRuler() {
        isRulerActive.toggle()
    }

    public mutating func setPenWidth(_ width: CGFloat) {
        penWidth = Self.snappedPenWidth(width)
    }

    // MARK: - Pen width stepping (0.1 pt to 2.0, then 1 pt)

    /// Clamps to `widthRange` and snaps to the nearest allowed pen
    /// width: 0.1, 0.2, …, 2.0, 3, 4, …, 24.
    public static func snappedPenWidth(_ width: CGFloat) -> CGFloat {
        let clamped = clamp(width, to: widthRange)
        if clamped <= 2.0 {
            return Swift.max(0.1, (clamped * 10).rounded() / 10)
        }
        if clamped < 2.5 {
            // Nearest allowed width below the 2.0 → 3 jump.
            return 2.0
        }
        return clamped.rounded()
    }

    /// Next allowed pen width above `width` (0.1 steps to 2.0, then
    /// 1 pt steps), clamped at the maximum.
    public static func penWidthSteppingUp(from width: CGFloat) -> CGFloat {
        let snapped = snappedPenWidth(width)
        if snapped < 2.0 {
            return snappedPenWidth(snapped + 0.1)
        }
        return Swift.min(snapped + 1, widthRange.upperBound)
    }

    /// Next allowed pen width below `width` (1 pt steps down to 3,
    /// then 2.0, then 0.1 steps), clamped at the 0.1 minimum.
    public static func penWidthSteppingDown(from width: CGFloat) -> CGFloat {
        let snapped = snappedPenWidth(width)
        if snapped > 3.0 {
            return snapped - 1
        }
        if snapped > 2.0 {
            return 2.0
        }
        return Swift.max(snappedPenWidth(snapped - 0.1), widthRange.lowerBound)
    }

    public mutating func setPenOpacity(_ opacity: CGFloat) {
        penOpacity = Self.clamp(opacity, to: Self.opacityRange)
    }

    public mutating func setHighlighterWidth(_ width: CGFloat) {
        highlighterWidth = Self.clamp(width, to: Self.highlighterWidthRange)
    }

    public mutating func setHighlighterOpacity(_ opacity: CGFloat) {
        highlighterOpacity = Self.clamp(opacity, to: Self.opacityRange)
    }

    public mutating func setEraserWidth(_ width: CGFloat) {
        eraserWidth = Self.clamp(width, to: Self.eraserWidthRange)
    }

    private static func clamp(_ value: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(value, range.lowerBound), range.upperBound)
    }
}
