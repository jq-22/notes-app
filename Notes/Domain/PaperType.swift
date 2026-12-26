//
//  PaperType.swift
//  Notes
//
//  Responsibility: Defines the available background paper patterns for a page and standard A4 geometry constants.
//  Inputs/Outputs: Pure value type (enum), Codable for JSON persistence.
//  Dependencies: Foundation, CoreGraphics.
//  Errors: None (exhaustive enum).
//  Tested in: NotesTests/Domain/NotebookHierarchyTests.swift
//

import CoreGraphics
import Foundation

/// Background paper style rendered behind the ink layer.
/// Changing a page's paper type never alters its ink strokes.
public enum PaperType: String, Codable, CaseIterable, Identifiable, Sendable {
    case lined
    case squared
    case blank

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .lined: return "Lined"
        case .squared: return "Squared"
        case .blank: return "Blank"
        }
    }

    public var systemImageName: String {
        switch self {
        case .lined: return "text.page"
        case .squared: return "squareshape.split.3x3"
        case .blank: return "doc"
        }
    }
}

/// Standard page geometry constants (A4 portrait at 72 DPI: 595 x 842 pt).
public enum PageGeometry {
    public static let a4Width: CGFloat = 595
    public static let a4Height: CGFloat = 842
    public static let a4Size = CGSize(width: a4Width, height: a4Height)
    public static let aspectRatio: CGFloat = a4Width / a4Height

    /// Spacing between horizontal lines on lined paper, or grid lines on squared paper.
    public static let lineSpacing: CGFloat = 28
    /// Top margin before the first horizontal line on lined paper.
    public static let topMargin: CGFloat = 56
    /// Left margin line x-offset on lined paper.
    public static let leftMarginOffset: CGFloat = 64

    /// Page fills the editor width edge-to-edge at fit-width (mockup
    /// frame 03): no inset frame around the page.
    public static let viewportPadding: CGFloat = 0
    /// Relative tolerance within which pinch-zoom automatically snaps to the fit-width scale.
    public static let fitWidthSnapRelativeTolerance: CGFloat = 0.08

    /// Computes the zoom scale that makes the A4 page fill the available horizontal viewport width (minus `padding` on each side; zero by default, edge-to-edge).
    public static func fitWidthZoomScale(forViewportWidth viewportWidth: CGFloat, padding: CGFloat = viewportPadding) -> CGFloat {
        let usableWidth = max(viewportWidth - (padding * 2), a4Width * 0.5)
        return max(0.5, usableWidth / a4Width)
    }

    /// Computes the zoom scale that fits the entire A4 page (both width and height) inside `viewportSize`.
    public static func fitWholePageZoomScale(forViewportSize viewportSize: CGSize, padding: CGFloat = viewportPadding) -> CGFloat {
        guard viewportSize.width > 0, viewportSize.height > 0 else { return 1.0 }
        let usableWidth = max(viewportSize.width - (padding * 2), a4Width * 0.5)
        let usableHeight = max(viewportSize.height - (padding * 2), a4Height * 0.5)
        return max(0.5, min(usableWidth / a4Width, usableHeight / a4Height))
    }

    /// Editing-mode minimum zoom: the page width maps to the available
    /// editor width (edge-to-edge). The page can never be zoomed out
    /// smaller than fit-width while editing; zooming in is unrestricted
    /// (up to the scroll view maximum). Recompute on rotation/resize.
    /// Reader mode (Stage 3) will fit the whole page instead.
    public static func editingMinimumZoomScale(forViewportWidth viewportWidth: CGFloat, padding: CGFloat = viewportPadding) -> CGFloat {
        fitWidthZoomScale(forViewportWidth: viewportWidth, padding: padding)
    }

    /// Editing opens at fit-width in both orientations.
    public static func defaultInitialZoomScale(forViewportSize viewportSize: CGSize, padding: CGFloat = viewportPadding) -> CGFloat {
        guard viewportSize.width > 0, viewportSize.height > 0 else { return 1.0 }
        return editingMinimumZoomScale(forViewportWidth: viewportSize.width, padding: padding)
    }

    /// Zoom after a viewport resize (rotation, split-view change):
    /// a page sitting at the old fit-width follows the new fit-width;
    /// a page zoomed in keeps its scale unless the new minimum is
    /// larger, in which case it clamps up to the new fit-width.
    public static func zoomScaleAfterResize(
        currentZoom: CGFloat,
        previousViewportWidth: CGFloat,
        newViewportWidth: CGFloat,
        padding: CGFloat = viewportPadding
    ) -> CGFloat {
        let newMinimum = editingMinimumZoomScale(forViewportWidth: newViewportWidth, padding: padding)
        let wasAtFitWidth = previousViewportWidth > 0
            && abs(currentZoom - editingMinimumZoomScale(forViewportWidth: previousViewportWidth, padding: padding)) < 0.02
        if wasAtFitWidth {
            return newMinimum
        }
        return max(currentZoom, newMinimum)
    }

    /// If `zoomScale` is within `fitWidthSnapRelativeTolerance` (±8%) of `fitWidthScale`, returns `fitWidthScale`; otherwise returns `zoomScale`.
    public static func snappedZoomScale(_ zoomScale: CGFloat, fitWidthScale: CGFloat) -> CGFloat {
        guard fitWidthScale > 0 else { return zoomScale }
        let relativeDiff = abs(zoomScale - fitWidthScale) / fitWidthScale
        if relativeDiff <= fitWidthSnapRelativeTolerance {
            return fitWidthScale
        }
        return zoomScale
    }
}
