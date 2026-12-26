//
//  ToolSizePresetsTests.swift
//  NotesTests
//
//  Stage 2: three preset sizes per writing tool + rubber — defaults,
//  clamping, persistence, tolerant decoding, selected-preset matching.
//

import Foundation
import Testing
@testable import Notes

struct ToolSizePresetsTests {

    @Test("Defaults are pen 1/2/4, highlighter 8/18/28, rubber 12/24/48")
    func defaults() {
        let presets = ToolSizePresets()
        #expect(presets.pen == [1, 2, 4])
        #expect(presets.highlighter == [8, 18, 28])
        #expect(presets.rubber == [12, 24, 48])
        #expect(presets.sizes(for: .pen) == presets.pen)
        #expect(presets.sizes(for: .highlighter) == presets.highlighter)
        #expect(presets.sizes(for: .eraser) == presets.rubber)
    }

    @Test("Values clamp to each tool's width range")
    func clamping() {
        var presets = ToolSizePresets(pen: [0, 2, 99], highlighter: [1, 18, 100], rubber: [1, 24, 500])
        #expect(presets.pen == [DrawingToolState.widthRange.lowerBound, 2, DrawingToolState.widthRange.upperBound])
        #expect(presets.highlighter.first == DrawingToolState.highlighterWidthRange.lowerBound)
        #expect(presets.highlighter.last == DrawingToolState.highlighterWidthRange.upperBound)
        #expect(presets.rubber.first == DrawingToolState.eraserWidthRange.lowerBound)
        #expect(presets.rubber.last == DrawingToolState.eraserWidthRange.upperBound)

        presets.setSize(1000, for: .pen, at: 1)
        #expect(presets.pen[1] == DrawingToolState.widthRange.upperBound)
        presets.setSize(-5, for: .eraser, at: 0)
        #expect(presets.rubber[0] == DrawingToolState.eraserWidthRange.lowerBound)
        // Out-of-range index is a no-op.
        presets.setSize(3, for: .pen, at: 7)
        #expect(presets.pen.count == 3)
    }

    @Test("Short arrays are padded from defaults")
    func padding() {
        let presets = ToolSizePresets(pen: [3], highlighter: [], rubber: [20, 30])
        #expect(presets.pen == [3, 2, 4])
        #expect(presets.highlighter == ToolSizePresets.defaultHighlighter)
        #expect(presets.rubber == [20, 30, 48])
    }

    @Test("Selected index matches preset widths only")
    func selectedIndex() {
        let presets = ToolSizePresets()
        #expect(presets.selectedIndex(for: .pen, width: 1) == 0)
        #expect(presets.selectedIndex(for: .pen, width: 2) == 1)
        #expect(presets.selectedIndex(for: .pen, width: 4) == 2)
        #expect(presets.selectedIndex(for: .pen, width: 3) == nil)
        #expect(presets.selectedIndex(for: .highlighter, width: 18) == 1)
        #expect(presets.selectedIndex(for: .eraser, width: 48) == 2)
    }

    @Test("Persistence round-trips through UserDefaults")
    func persistence() throws {
        let suiteName = "ToolSizePresetsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(ToolSizePresets.load(from: defaults) == ToolSizePresets())

        var presets = ToolSizePresets()
        presets.setSize(1.5, for: .pen, at: 0)
        presets.setSize(20, for: .highlighter, at: 1)
        presets.setSize(36, for: .eraser, at: 2)
        presets.save(to: defaults)

        #expect(ToolSizePresets.load(from: defaults) == presets)
    }

    @Test("Decoding tolerates missing tools and clamps stored values")
    func tolerantDecoding() throws {
        let partial = Data(#"{"pen":[2,3,6]}"#.utf8)
        let decodedPartial = try JSONDecoder().decode(ToolSizePresets.self, from: partial)
        #expect(decodedPartial.pen == [2, 3, 6])
        #expect(decodedPartial.highlighter == ToolSizePresets.defaultHighlighter)
        #expect(decodedPartial.rubber == ToolSizePresets.defaultRubber)

        let wild = Data(#"{"pen":[0,2,999],"highlighter":[8,18,28],"rubber":[12,24,48]}"#.utf8)
        let decodedWild = try JSONDecoder().decode(ToolSizePresets.self, from: wild)
        #expect(decodedWild.pen.first == DrawingToolState.widthRange.lowerBound)
        #expect(decodedWild.pen.last == DrawingToolState.widthRange.upperBound)
    }
}
