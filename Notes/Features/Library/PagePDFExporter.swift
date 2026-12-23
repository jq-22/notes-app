//
//  PagePDFExporter.swift
//  Notes
//
//  Responsibility: Renders one or more `Page`s (including their A4 paper pattern — lined, squared, or blank — and `PKDrawing` ink strokes) into a multi-page vector PDF file for sharing via `UIActivityViewController` / `ShareLink`.
//  Dependencies: Foundation, UIKit, PencilKit, Domain.
//  Errors: Throws standard `Error` if the temporary PDF file cannot be written.
//

import CoreGraphics
import Foundation
import PencilKit
import UIKit

public struct ExportablePageInput: Sendable {
    public let page: Page
    public let effectivePaperType: PaperType
    public let drawingData: Data?

    public init(page: Page, effectivePaperType: PaperType, drawingData: Data?) {
        self.page = page
        self.effectivePaperType = effectivePaperType
        self.drawingData = drawingData
    }
}

public enum PagePDFExporter {

    /// Generates a PDF file in the temporary directory containing each page in `inputs` at A4 portrait size (595 x 842 pt).
    @MainActor
    public static func exportPDF(
        pages inputs: [ExportablePageInput],
        fileNameTitle: String,
        assetDataProvider: (UUID) -> Data? = { _ in nil }
    ) throws -> URL {
        let pageBounds = CGRect(origin: .zero, size: PageGeometry.a4Size)
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)

        let pdfData = renderer.pdfData { context in
            let lightTraits = UITraitCollection(userInterfaceStyle: .light)
            for input in inputs {
                context.beginPage()
                let cgContext = context.cgContext

                // 1. White A4 background
                cgContext.setFillColor(UIColor.white.cgColor)
                cgContext.fill(pageBounds)

                // 2. Paper lines/grid
                drawPaperPattern(input.effectivePaperType, in: pageBounds, cgContext: cgContext)

                // 3. Placed PageObjects (Basic Shapes, Images, Tables, Page Links, Text Boxes, Stroke/Library objects)
                lightTraits.performAsCurrent {
                    drawPageObjects(input.page.objects, assetDataProvider: assetDataProvider, cgContext: cgContext)
                }

                // 4. Ink strokes from PKDrawing
                if let data = input.drawingData,
                   !data.isEmpty,
                   let drawing = try? PKDrawing(data: data),
                   !drawing.strokes.isEmpty {
                    var inkImage: UIImage?
                    lightTraits.performAsCurrent {
                        inkImage = drawing.withAdaptiveMonochromeInk().image(from: pageBounds, scale: 2.0)
                    }
                    inkImage?.draw(in: pageBounds)
                }
            }
        }

        let safeName = sanitizedFileName(from: fileNameTitle)
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeName).pdf", isDirectory: false)
        try pdfData.write(to: outputURL, options: [.atomic])
        return outputURL
    }

    @MainActor
    private static func drawPageObjects(
        _ objects: [PageObject],
        assetDataProvider: (UUID) -> Data?,
        cgContext: CGContext
    ) {
        let sorted = objects.sorted { lhs, rhs in
            if lhs.zIndex == rhs.zIndex { return lhs.createdAt < rhs.createdAt }
            return lhs.zIndex < rhs.zIndex
        }

        for object in sorted {
            cgContext.saveGState()
            cgContext.translateBy(x: object.center.x, y: object.center.y)
            cgContext.rotate(by: object.rotation)
            let localRect = CGRect(x: -object.width * 0.5, y: -object.height * 0.5, width: object.width, height: object.height)

            switch object.kind {
            case .basicShape(let shapeKind, let strokeColor, let strokeWidth):
                let inset = Swift.max(strokeWidth * 0.5 + 1.0, 2.0)
                let drawRect = localRect.insetBy(dx: inset, dy: inset)
                cgContext.setStrokeColor(strokeColor.uiColor(opacity: 1.0).cgColor)
                cgContext.setLineWidth(strokeWidth)
                cgContext.setLineCap(.round)
                cgContext.setLineJoin(.round)

                switch shapeKind {
                case .rectangle:
                    let path = UIBezierPath(roundedRect: drawRect, cornerRadius: 2.0)
                    cgContext.addPath(path.cgPath)
                    cgContext.strokePath()
                case .circle:
                    cgContext.strokeEllipse(in: drawRect)
                case .line:
                    cgContext.move(to: CGPoint(x: drawRect.minX, y: 0))
                    cgContext.addLine(to: CGPoint(x: drawRect.maxX, y: 0))
                    cgContext.strokePath()
                case .arrow:
                    let start = CGPoint(x: drawRect.minX, y: 0)
                    let end = CGPoint(x: drawRect.maxX, y: 0)
                    cgContext.move(to: start)
                    cgContext.addLine(to: end)
                    let headLength = Swift.min(Swift.max(strokeWidth * 4.2, 14.0), drawRect.width * 0.42)
                    let headAngle: CGFloat = .pi / 6.0
                    let wing1 = CGPoint(
                        x: end.x - headLength * cos(-headAngle),
                        y: end.y - headLength * sin(-headAngle)
                    )
                    let wing2 = CGPoint(
                        x: end.x - headLength * cos(headAngle),
                        y: end.y - headLength * sin(headAngle)
                    )
                    cgContext.move(to: end)
                    cgContext.addLine(to: wing1)
                    cgContext.move(to: end)
                    cgContext.addLine(to: wing2)
                    cgContext.strokePath()
                }

            case .image(let assetID):
                if let data = assetDataProvider(assetID), let uiImage = UIImage(data: data) {
                    uiImage.draw(in: localRect)
                }

            case .strokeGroup(let drawingData, let sourceW, let sourceH, let tintOverride):
                if let img = PageObjectContentView.renderStrokeGroupImage(
                    drawingData: drawingData,
                    sourceSize: CGSize(width: sourceW, height: sourceH),
                    targetSize: CGSize(width: object.width, height: object.height),
                    tintOverride: tintOverride
                ) {
                    img.draw(in: localRect)
                }

            case .table(let table):
                // Table geometry below is drawn from a top-left origin, but
                // the context is centred on the object; shift into localRect
                // so the table lands where it appears on the page.
                cgContext.translateBy(x: localRect.minX, y: localRect.minY)
                let w = object.width
                let h = object.height
                let colWidths = object.tableColumnWidths()
                let rowHeights = object.tableRowHeights()

                let uiColor = table.strokeColor.uiColor(opacity: 1.0)
                cgContext.setStrokeColor(uiColor.cgColor)

                // Striped rows fill if enabled
                if table.isStriped {
                    var currentY: CGFloat = 0
                    for rowIdx in 0..<rowHeights.count {
                        let rowH = rowHeights[rowIdx]
                        if rowIdx % 2 == 1 {
                            cgContext.setFillColor(uiColor.withAlphaComponent(0.04).cgColor)
                            cgContext.fill(CGRect(x: 0, y: currentY, width: w, height: rowH))
                        }
                        currentY += rowH
                    }
                }

                if table.hasHeaderRow, let firstH = rowHeights.first {
                    cgContext.setFillColor(uiColor.withAlphaComponent(0.10).cgColor)
                    cgContext.fill(CGRect(x: 0, y: 0, width: w, height: firstH))
                }

                // Outer border
                cgContext.setLineWidth(1.8)
                cgContext.stroke(CGRect(x: 0, y: 0, width: w, height: h))

                // Column dividers
                cgContext.setLineWidth(1.0)
                var currentX: CGFloat = 0
                for colIdx in 0..<(colWidths.count - 1) {
                    currentX += colWidths[colIdx]
                    cgContext.move(to: CGPoint(x: currentX, y: 0))
                    cgContext.addLine(to: CGPoint(x: currentX, y: h))
                }
                cgContext.strokePath()

                // Row dividers
                var currentY: CGFloat = 0
                for rowIdx in 0..<(rowHeights.count - 1) {
                    currentY += rowHeights[rowIdx]
                    cgContext.move(to: CGPoint(x: 0, y: currentY))
                    cgContext.addLine(to: CGPoint(x: w, y: currentY))
                }
                cgContext.strokePath()

                // Cell texts in text mode or when saved
                if !table.cellTexts.isEmpty {
                    let font = table.textStyle.resolvedUIFont()
                    let textColor = table.textStyle.textColor.uiColor(opacity: 1.0)
                    let paragraphStyle = NSMutableParagraphStyle()
                    paragraphStyle.alignment = table.textStyle.alignment.nsTextAlignment
                    paragraphStyle.lineBreakMode = .byWordWrapping
                    let textAttrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: textColor,
                        .paragraphStyle: paragraphStyle
                    ]
                    var cellY: CGFloat = 0
                    for r in 0..<rowHeights.count {
                        let rowH = rowHeights[r]
                        var cellX: CGFloat = 0
                        for c in 0..<colWidths.count {
                            let colW = colWidths[c]
                            let key = "\(r),\(c)"
                            if let cellText = table.cellTexts[key], !cellText.isEmpty {
                                let cellRect = CGRect(
                                    x: cellX + 4,
                                    y: cellY + 3,
                                    width: Swift.max(1, colW - 8),
                                    height: Swift.max(1, rowH - 6)
                                )
                                cgContext.saveGState()
                                cgContext.clip(to: cellRect)
                                (cellText as NSString).draw(in: cellRect, withAttributes: textAttrs)
                                cgContext.restoreGState()
                            }
                            cellX += colW
                        }
                        cellY += rowH
                    }
                }

            case .pageLink(_, _, _, let fallbackTitle):
                // Same centred-context shift as the table case above.
                cgContext.translateBy(x: localRect.minX, y: localRect.minY)
                let cardRect = CGRect(x: 0, y: 0, width: object.width, height: object.height)
                let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
                cgContext.setFillColor(UIColor.secondarySystemBackground.cgColor)
                cgContext.addPath(cardPath)
                cgContext.fillPath()
                cgContext.setStrokeColor(UIColor.systemBlue.withAlphaComponent(0.4).cgColor)
                cgContext.setLineWidth(1.0)
                cgContext.addPath(cardPath)
                cgContext.strokePath()

                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: UIColor.label
                ]
                let titleRect = CGRect(x: 10, y: (object.height - 16) * 0.5, width: object.width - 20, height: 16)
                (fallbackTitle as NSString).draw(in: titleRect, withAttributes: attrs)

            case .textBox(let text, let style):
                let cardPath = UIBezierPath(roundedRect: localRect, cornerRadius: TextBoxLayout.cornerRadius)

                if let bgColor = style.backgroundColor {
                    cgContext.setFillColor(bgColor.uiColor(opacity: 1.0).cgColor)
                    cgContext.addPath(cardPath.cgPath)
                    cgContext.fillPath()
                }

                if let borderColor = style.borderColor {
                    let inset = TextBoxLayout.borderWidth * 0.5
                    let borderRect = localRect.insetBy(dx: inset, dy: inset)
                    let borderPath = UIBezierPath(
                        roundedRect: borderRect,
                        cornerRadius: Swift.max(0, TextBoxLayout.cornerRadius - inset)
                    )
                    cgContext.setStrokeColor(borderColor.uiColor(opacity: 1.0).cgColor)
                    cgContext.setLineWidth(TextBoxLayout.borderWidth)
                    cgContext.addPath(borderPath.cgPath)
                    cgContext.strokePath()
                }

                if !text.isEmpty {
                    cgContext.saveGState()
                    cgContext.addPath(cardPath.cgPath)
                    cgContext.clip()

                    let textRect = localRect.insetBy(dx: TextBoxLayout.textPadding, dy: TextBoxLayout.textPadding)
                    let paragraphStyle = NSMutableParagraphStyle()
                    paragraphStyle.alignment = style.alignment.nsTextAlignment
                    paragraphStyle.lineBreakMode = .byWordWrapping

                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: style.resolvedUIFont(),
                        .foregroundColor: style.textColor.uiColor(opacity: 1.0),
                        .paragraphStyle: paragraphStyle
                    ]
                    NSAttributedString(string: text, attributes: attrs).draw(
                        with: textRect,
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        context: nil
                    )
                    cgContext.restoreGState()
                }
            }

            cgContext.restoreGState()
        }
    }

    private static func drawPaperPattern(_ paperType: PaperType, in rect: CGRect, cgContext: CGContext) {
        let spacing = PageGeometry.lineSpacing
        guard spacing > 2 else { return }

        let ruleColor = UIColor.black.withAlphaComponent(0.14).cgColor
        let marginColor = UIColor.systemRed.withAlphaComponent(0.28).cgColor

        cgContext.saveGState()
        defer { cgContext.restoreGState() }

        switch paperType {
        case .blank:
            break

        case .lined:
            cgContext.setStrokeColor(ruleColor)
            cgContext.setLineWidth(0.75)
            var y = PageGeometry.topMargin
            while y < rect.height {
                cgContext.move(to: CGPoint(x: 0, y: y))
                cgContext.addLine(to: CGPoint(x: rect.width, y: y))
                y += spacing
            }
            cgContext.strokePath()

            cgContext.setStrokeColor(marginColor)
            cgContext.setLineWidth(1.0)
            cgContext.move(to: CGPoint(x: PageGeometry.leftMarginOffset, y: 0))
            cgContext.addLine(to: CGPoint(x: PageGeometry.leftMarginOffset, y: rect.height))
            cgContext.strokePath()

        case .squared:
            cgContext.setStrokeColor(ruleColor)
            cgContext.setLineWidth(0.65)
            var x = spacing
            while x < rect.width {
                cgContext.move(to: CGPoint(x: x, y: 0))
                cgContext.addLine(to: CGPoint(x: x, y: rect.height))
                x += spacing
            }
            var y = spacing
            while y < rect.height {
                cgContext.move(to: CGPoint(x: 0, y: y))
                cgContext.addLine(to: CGPoint(x: rect.width, y: y))
                y += spacing
            }
            cgContext.strokePath()
        }
    }

    private static func sanitizedFileName(from raw: String) -> String {
        let invalidCharacters = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = raw
            .components(separatedBy: invalidCharacters)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Notes-Export" : cleaned
    }
}
