//
//  PaperBackgroundView.swift
//  Notes
//
//  Responsibility: Renders the A4 background paper layer (lined, squared, or blank) behind the canvas.
//  Paper is a separate visual layer and is never baked into the ink drawing.
//  Dependencies: SwiftUI, Domain (PaperType, PageGeometry), DesignSystem (Theme).
//

import SwiftUI

public struct PaperBackgroundView: View {
    @Environment(\.displayScale) private var envDisplayScale: CGFloat

    public let paperType: PaperType
    public var lineSpacing: CGFloat
    public var showMarginLine: Bool
    public var displayScale: CGFloat?
    /// Multiplies all paper geometry when the view's bounds are a
    /// scaled-up page (editor canvas is built at max-zoom size).
    public var geometryScale: CGFloat

    public init(
        paperType: PaperType,
        lineSpacing: CGFloat = PageGeometry.lineSpacing,
        showMarginLine: Bool = true,
        displayScale: CGFloat? = nil,
        geometryScale: CGFloat = 1
    ) {
        self.paperType = paperType
        self.lineSpacing = lineSpacing
        self.showMarginLine = showMarginLine
        self.displayScale = displayScale
        self.geometryScale = geometryScale
    }

    private var effectiveScale: CGFloat {
        let scale = displayScale ?? envDisplayScale
        return scale > 0 ? scale : 2.0
    }

    public var body: some View {
        Canvas { context, size in
            guard lineSpacing > 2 else { return }
            // Guide photo: closely spaced, very faint rules.
            let ruleSpacing = lineSpacing * 0.68 * geometryScale

            let hairline = Swift.max(1.0 / effectiveScale, 0.75)
            let marginLineWidth = Swift.max(hairline * 1.5, 1.0)

            switch paperType {
            case .blank:
                break

            case .lined:
                var rulesPath = Path()
                let startY = showMarginLine ? PageGeometry.topMargin * geometryScale : ruleSpacing
                var y = startY
                while y < size.height {
                    rulesPath.move(to: CGPoint(x: 0, y: y))
                    rulesPath.addLine(to: CGPoint(x: size.width, y: y))
                    y += ruleSpacing
                }
                context.stroke(rulesPath, with: .color(Theme.Colors.paperRuleLine), lineWidth: hairline)

                if showMarginLine && size.width > PageGeometry.leftMarginOffset * geometryScale * 1.5 {
                    var marginPath = Path()
                    marginPath.move(to: CGPoint(x: PageGeometry.leftMarginOffset * geometryScale, y: 0))
                    marginPath.addLine(to: CGPoint(x: PageGeometry.leftMarginOffset * geometryScale, y: size.height))
                    context.stroke(marginPath, with: .color(Theme.Colors.paperMarginLine), lineWidth: marginLineWidth)
                }

            case .squared:
                var gridPath = Path()
                var x = ruleSpacing
                while x < size.width {
                    gridPath.move(to: CGPoint(x: x, y: 0))
                    gridPath.addLine(to: CGPoint(x: x, y: size.height))
                    x += ruleSpacing
                }
                var y = ruleSpacing
                while y < size.height {
                    gridPath.move(to: CGPoint(x: 0, y: y))
                    gridPath.addLine(to: CGPoint(x: size.width, y: y))
                    y += ruleSpacing
                }
                context.stroke(gridPath, with: .color(Theme.Colors.paperRuleLine), lineWidth: hairline)
            }
        }
        .background(Theme.Colors.pageBackground)
    }
}
