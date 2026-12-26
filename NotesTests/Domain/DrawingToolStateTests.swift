//
//  DrawingToolStateTests.swift
//  NotesTests
//
//  Responsibility: Unit tests for `DrawingToolState`:
//    1. Tool selection and Apple Pencil double-tap toggle between active inking tool (Pen / Highlighter) and Rubber (Eraser)
//    2. Size and opacity clamping for Pen, Highlighter, and Rubber
//    3. Ruler overlay independent toggle
//    4. Input policy touch counts (1-finger swipe in Pencil mode vs 2-finger swipe in Finger-drawing mode)
//

import CoreGraphics
import Foundation
import SwiftUI
import UIKit
import Testing
@testable import Notes

@Suite("Domain — DrawingToolState & Apple Pencil Double-Tap")
struct DrawingToolStateTests {

    @Test("Apple Pencil double-tap toggles between Pen/Highlighter and Rubber (Eraser)")
    func pencilDoubleTapTogglesEraserAndRestoresPreviousInkingTool() {
        var state = DrawingToolState()
        #expect(state.activeTool == .pen)

        // Double-tap while on Pen -> switches to Rubber
        state.handlePencilDoubleTapToggleEraser()
        #expect(state.activeTool == .eraser)
        #expect(state.previousInkingTool == .pen)

        // Double-tap again while on Rubber -> returns to Pen
        state.handlePencilDoubleTapToggleEraser()
        #expect(state.activeTool == .pen)

        // Select Highlighter, then double-tap -> switches to Rubber, then back to Highlighter
        state.selectTool(.highlighter)
        #expect(state.activeTool == .highlighter)

        state.handlePencilDoubleTapToggleEraser()
        #expect(state.activeTool == .eraser)
        #expect(state.previousInkingTool == .highlighter)

        state.handlePencilDoubleTapToggleEraser()
        #expect(state.activeTool == .highlighter)
    }

    @Test("Widths and opacities clamp to valid ranges")
    func widthAndOpacityClamping() {
        var state = DrawingToolState()

        state.setPenWidth(500)
        #expect(state.penWidth == DrawingToolState.widthRange.upperBound)
        state.setPenWidth(0.1)
        #expect(state.penWidth == DrawingToolState.widthRange.lowerBound)

        state.setPenOpacity(2.0)
        #expect(state.penOpacity == DrawingToolState.opacityRange.upperBound)
        state.setPenOpacity(0.01)
        #expect(state.penOpacity == DrawingToolState.opacityRange.lowerBound)

        state.setHighlighterWidth(100)
        #expect(state.highlighterWidth == DrawingToolState.highlighterWidthRange.upperBound)
        state.setHighlighterOpacity(0.0)
        #expect(state.highlighterOpacity == DrawingToolState.opacityRange.lowerBound)

        state.setEraserWidth(200)
        #expect(state.eraserWidth == DrawingToolState.eraserWidthRange.upperBound)
    }

    @Test("Pen width steps by 0.1 from 0.1 to 2.0, then by 1")
    func penWidthStepping() {
        #expect(DrawingToolState.widthRange.lowerBound == 0.1)
        #expect(DrawingToolState.penWidthSteppingUp(from: 0.1) == 0.2)
        #expect(DrawingToolState.penWidthSteppingUp(from: 0.2) == 0.3)
        #expect(DrawingToolState.penWidthSteppingUp(from: 1.9) == 2.0)
        #expect(DrawingToolState.penWidthSteppingUp(from: 2.0) == 3.0)
        #expect(DrawingToolState.penWidthSteppingUp(from: 3.0) == 4.0)
        #expect(DrawingToolState.penWidthSteppingUp(from: 24.0) == 24.0)
        #expect(DrawingToolState.penWidthSteppingDown(from: 0.3) == 0.2)
        #expect(DrawingToolState.penWidthSteppingDown(from: 0.1) == 0.1)
        #expect(DrawingToolState.penWidthSteppingDown(from: 2.0) == 1.9)
        #expect(DrawingToolState.penWidthSteppingDown(from: 3.0) == 2.0)
        #expect(DrawingToolState.penWidthSteppingDown(from: 4.0) == 3.0)
    }

    @Test("Pen widths snap to allowed steps and clamp at 0.1")
    func penWidthSnapping() {
        #expect(DrawingToolState.snappedPenWidth(0) == 0.1)
        #expect(DrawingToolState.snappedPenWidth(0.04) == 0.1)
        #expect(DrawingToolState.snappedPenWidth(0.26) == 0.3)
        #expect(DrawingToolState.snappedPenWidth(1.5) == 1.5)
        #expect(DrawingToolState.snappedPenWidth(2.4) == 2.0)
        #expect(DrawingToolState.snappedPenWidth(2.5) == 3.0)
        #expect(DrawingToolState.snappedPenWidth(3.6) == 4.0)
        #expect(DrawingToolState.snappedPenWidth(99) == 24.0)

        var state = DrawingToolState(penWidth: 0.3)
        #expect(state.penWidth == 0.3)
        state.setPenWidth(0.05)
        #expect(state.penWidth == 0.1)
    }

    @Test("Stored pen width snaps to allowed steps on decode")
    func penWidthDecodeSnapping() throws {
        let json = Data(#"{"penWidth":2.5}"#.utf8)
        let decoded = try JSONDecoder().decode(DrawingToolState.self, from: json)
        #expect(decoded.penWidth == 3.0)
        // Missing fields take defaults.
        #expect(decoded.activeTool == .pen)
        #expect(decoded.highlighterWidth == 18.0)
    }

    @Test("Ruler toggles independently without losing active drawing tool")
    func rulerIndependentToggle() {
        var state = DrawingToolState()
        state.selectTool(.highlighter)
        #expect(state.isRulerActive == false)

        state.toggleRuler()
        #expect(state.isRulerActive == true)
        #expect(state.activeTool == .highlighter)

        state.toggleRuler()
        #expect(state.isRulerActive == false)
        #expect(state.activeTool == .highlighter)
    }

    @Test("InkColorPreset dynamically adapts monochrome swatch display and name between Light and Dark mode")
    func inkColorPresetAdaptsMonochromeSwatchesToLightAndDarkMode() {
        // Light Mode: Black swatch is dark, White swatch is white
        #expect(InkColorPreset.black.inkDisplayColor(for: .light) == Color(red: 0.08, green: 0.08, blue: 0.08))
        #expect(InkColorPreset.black.inkDisplayName(for: .light) == "Black")
        #expect(InkColorPreset.white.inkDisplayColor(for: .light) == Color.white)
        #expect(InkColorPreset.white.inkDisplayName(for: .light) == "White")

        // Dark Mode: Black preset draws white ink, so swatch displays as White (Adaptive).
        // White preset draws black ink, so swatch displays as Black.
        #expect(InkColorPreset.black.inkDisplayColor(for: .dark) == Color.white)
        #expect(InkColorPreset.black.inkDisplayName(for: .dark) == "White (Adaptive)")
        #expect(InkColorPreset.white.inkDisplayColor(for: .dark) == Color(red: 0.08, green: 0.08, blue: 0.08))
        #expect(InkColorPreset.white.inkDisplayName(for: .dark) == "Black")

        // Chromatic colors stay identical across light and dark mode
        for preset in [InkColorPreset.blue, .red, .green, .orange, .purple, .yellow] {
            #expect(preset.inkDisplayColor(for: .light) == preset.inkDisplayColor(for: .dark))
            #expect(preset.inkDisplayName(for: .light) == preset.displayName)
            #expect(preset.inkDisplayName(for: .dark) == preset.displayName)
        }
    }

    @Test("InkColorPreset decodes legacy 'primary' identifier to .black")
    func legacyPrimaryDecoding() throws {
        let json = "\"primary\"".data(using: .utf8)!
        let decoded = try JSONDecoder().decode(InkColorPreset.self, from: json)
        #expect(decoded == .black)
    }

    @Test("Monochrome presets hand PencilKit exact black/white so it inverts them in Dark Mode")
    func monochromePresetsUseExactPencilKitInk() {
        func components(_ color: UIColor) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b, a]
        }
        #expect(components(InkColorPreset.black.pencilKitInkColor(opacity: 1)) == [0, 0, 0, 1])
        #expect(components(InkColorPreset.white.pencilKitInkColor(opacity: 1)) == [1, 1, 1, 1])
        #expect(components(InkColorPreset.black.pencilKitInkColor(opacity: 0.5))[3] == 0.5)

        // Non-PencilKit rendering resolves per scheme: near-white in Dark Mode.
        #expect(components(InkColorPreset.black.uiColor(opacity: 1, colorScheme: .dark))[0] > 0.9)
        #expect(components(InkColorPreset.black.uiColor(opacity: 1, colorScheme: .light))[0] < 0.1)
        #expect(components(InkColorPreset.white.uiColor(opacity: 1, colorScheme: .dark))[0] < 0.1)
        #expect(components(InkColorPreset.white.uiColor(opacity: 1, colorScheme: .light))[0] > 0.9)
    }

    @Test("Legacy near-black/near-white stroke colours snap to adaptive exact black/white")
    func legacyStrokeColoursSnapToAdaptiveInk() {
        func red(_ color: UIColor) -> CGFloat {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return r
        }
        let legacyBlack = UIColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 0.8)
        #expect(red(InkColorPreset.adaptivePencilKitColor(for: legacyBlack)) == 0)
        let legacyWhite = UIColor(red: 0.98, green: 0.98, blue: 0.98, alpha: 1)
        #expect(red(InkColorPreset.adaptivePencilKitColor(for: legacyWhite)) == 1)
        // Chromatic and mid-tone colours are untouched.
        #expect(InkColorPreset.adaptivePencilKitColor(for: .systemBlue) == UIColor.systemBlue)
        let grey = UIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        #expect(red(InkColorPreset.adaptivePencilKitColor(for: grey)) == 0.5)
    }
}
