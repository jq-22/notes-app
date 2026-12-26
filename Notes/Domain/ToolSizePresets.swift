//
//  ToolSizePresets.swift
//  Notes
//
//  Responsibility: Three preset sizes (pt) per writing tool (pen,
//  highlighter) and the rubber. Quick-selected from the tool popovers;
//  the values themselves are editable in Settings and persisted in
//  UserDefaults. Pure value type, clamped to each tool's width range.
//  Dependencies: Foundation, CoreGraphics (DrawingToolState ranges).
//  Tested in: NotesTests/Domain/ToolSizePresetsTests.swift
//  (CI retrigger after runner-capacity cancellation.)
//

import CoreGraphics
import Foundation

public struct ToolSizePresets: Codable, Equatable, Sendable {
    public static let presetCount = 3
    public static let defaultsKey = "Notes.toolSizePresets"

    public static let defaultPen: [CGFloat] = [1, 2, 4]
    public static let defaultHighlighter: [CGFloat] = [8, 18, 28]
    public static let defaultRubber: [CGFloat] = [12, 24, 48]

    public private(set) var pen: [CGFloat]
    public private(set) var highlighter: [CGFloat]
    public private(set) var rubber: [CGFloat]

    public init(
        pen: [CGFloat] = ToolSizePresets.defaultPen,
        highlighter: [CGFloat] = ToolSizePresets.defaultHighlighter,
        rubber: [CGFloat] = ToolSizePresets.defaultRubber
    ) {
        self.pen = Self.normalised(pen, defaults: Self.defaultPen, range: DrawingToolState.widthRange)
        self.highlighter = Self.normalised(
            highlighter, defaults: Self.defaultHighlighter, range: DrawingToolState.highlighterWidthRange
        )
        self.rubber = Self.normalised(rubber, defaults: Self.defaultRubber, range: DrawingToolState.eraserWidthRange)
    }

    // MARK: - Access

    public func sizes(for tool: DrawingToolKind) -> [CGFloat] {
        switch tool {
        case .pen: return pen
        case .highlighter: return highlighter
        case .eraser: return rubber
        }
    }

    public mutating func setSize(_ size: CGFloat, for tool: DrawingToolKind, at index: Int) {
        guard (0..<Self.presetCount).contains(index) else { return }
        switch tool {
        case .pen:
            pen[index] = Self.clamp(size, to: DrawingToolState.widthRange)
        case .highlighter:
            highlighter[index] = Self.clamp(size, to: DrawingToolState.highlighterWidthRange)
        case .eraser:
            rubber[index] = Self.clamp(size, to: DrawingToolState.eraserWidthRange)
        }
    }

    /// Index of the preset matching `width` (within half a point), if any.
    /// Fine-adjusted slider widths that match no preset return nil, so no
    /// preset dot shows as selected.
    public func selectedIndex(for tool: DrawingToolKind, width: CGFloat) -> Int? {
        sizes(for: tool).firstIndex { abs($0 - width) < 0.26 }
    }

    // MARK: - Persistence

    public static func load(from defaults: UserDefaults = .standard) -> ToolSizePresets {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(ToolSizePresets.self, from: data) else {
            return ToolSizePresets()
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    // MARK: - Codable (tolerant: missing/short arrays fall back per tool)

    private enum CodingKeys: String, CodingKey {
        case pen, highlighter, rubber
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let pen = try container.decodeIfPresent([CGFloat].self, forKey: .pen) ?? Self.defaultPen
        let highlighter = try container.decodeIfPresent([CGFloat].self, forKey: .highlighter)
            ?? Self.defaultHighlighter
        let rubber = try container.decodeIfPresent([CGFloat].self, forKey: .rubber) ?? Self.defaultRubber
        self.init(pen: pen, highlighter: highlighter, rubber: rubber)
    }

    // MARK: - Helpers

    private static func normalised(
        _ values: [CGFloat],
        defaults: [CGFloat],
        range: ClosedRange<CGFloat>
    ) -> [CGFloat] {
        (0..<presetCount).map { index in
            let value = index < values.count ? values[index] : defaults[index]
            return clamp(value, to: range)
        }
    }

    private static func clamp(_ value: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(value, range.lowerBound), range.upperBound)
    }
}
