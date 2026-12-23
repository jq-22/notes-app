//
//  NotebookHierarchyTests.swift
//  NotesTests
//
//  Responsibility: Unit tests for Domain models (`Notebook`, `NoteSection`, `Page`, `PaperType`).
//

import Foundation
import Testing
import UIKit
@testable import Notes

@Suite("Domain — Notebook, Section, and Page Hierarchy")
struct NotebookHierarchyTests {

    @Test("Page resolves effective paper type from override or notebook default")
    func pageEffectivePaperType() {
        var page = Page(title: "Lecture 1", paperTypeOverride: nil)
        #expect(page.effectivePaperType(notebookDefault: .lined) == .lined)
        #expect(page.effectivePaperType(notebookDefault: .squared) == .squared)

        page.setPaperTypeOverride(.blank)
        #expect(page.effectivePaperType(notebookDefault: .lined) == .blank)

        page.setPaperTypeOverride(nil)
        #expect(page.effectivePaperType(notebookDefault: .squared) == .squared)
    }

    @Test("Empty or whitespace titles are sanitized to non-empty defaults")
    func titleSanitization() {
        let notebook = Notebook(title: "   \n ")
        let section = NoteSection(title: "")
        let page = Page(title: "   ")

        #expect(notebook.title == "Untitled Notebook")
        #expect(section.title == "Untitled Section")
        #expect(page.title == "Untitled Page")
    }

    @Test("Adding a page below a specific page inserts immediately after it and preserves UUIDs")
    func insertPageBelowTarget() {
        var section = NoteSection(title: "Circuit Analysis")
        let first = section.addPage(title: "Page A")
        let second = section.addPage(title: "Page B", afterPageID: first.id)
        let middle = section.addPage(title: "Page A.5", afterPageID: first.id)

        #expect(section.pages.map(\.id) == [first.id, middle.id, second.id])
        #expect(section.pages.map(\.title) == ["Page A", "Page A.5", "Page B"])
        #expect(middle.paperTypeOverride == nil)
    }

    @Test("Reordering sections and pages preserves permanent UUIDs")
    func reorderingPreservesUUIDs() {
        var notebook = Notebook(title: "Engineering Maths", defaultPaperType: .squared)
        let sec1 = notebook.addSection(title: "Linear Algebra")
        let sec2 = notebook.addSection(title: "Differential Equations")
        let sec3 = notebook.addSection(title: "Fourier Transform")

        // Move first section to the end
        notebook.moveSections(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(notebook.sections.map(\.id) == [sec2.id, sec3.id, sec1.id])
    }

    @Test("Deleting unknown section or page ID is a safe no-op")
    func deletingUnknownIDsIsSafe() {
        var notebook = Notebook(title: "Verification Plan")
        let section = notebook.addSection(title: "PCIe")
        #expect(notebook.deleteSection(id: UUID()) == nil)
        #expect(notebook.sections.count == 1)

        var mutableSection = section
        #expect(mutableSection.deletePage(id: UUID()) == nil)
        #expect(mutableSection.pages.count == 1)
    }

    @Test("PageGeometry calculates fit-to-width and snaps nearby zoom scales in both portrait and landscape")
    func pageGeometryFitAndSnapWidth() {
        // 12.9-inch iPad Pro portrait viewport width (1024 pt) -> fitWidth = (1024 - 48) / 595 = ~1.64x
        let portraitSize = CGSize(width: 1024, height: 1366)
        let portraitFitWidth = PageGeometry.fitWidthZoomScale(forViewportWidth: portraitSize.width)
        #expect(portraitFitWidth > 1.60 && portraitFitWidth < 1.68)
        #expect(PageGeometry.defaultInitialZoomScale(forViewportSize: portraitSize) == portraitFitWidth)

        // Snap within ±8% of fitWidth snaps directly to portraitFitWidth
        let slightlyOff = portraitFitWidth * 1.05
        #expect(PageGeometry.snappedZoomScale(slightlyOff, fitWidthScale: portraitFitWidth) == portraitFitWidth)

        // Far away zoom scale (e.g. 3.0x) is not snapped
        #expect(PageGeometry.snappedZoomScale(3.0, fitWidthScale: portraitFitWidth) == 3.0)

        // Landscape viewport (1366 x 1024)
        let landscapeSize = CGSize(width: 1366, height: 1024)
        let landscapeFitWidth = PageGeometry.fitWidthZoomScale(forViewportWidth: landscapeSize.width)
        #expect(landscapeFitWidth > 2.15 && landscapeFitWidth < 2.25)
        let landscapeInitial = PageGeometry.defaultInitialZoomScale(forViewportSize: landscapeSize)
        #expect(landscapeInitial >= 1.15 && landscapeInitial <= landscapeFitWidth)
    }

    @Test("Page bookmarks toggle correctly, preserve timestamps, and support backward-compatible decoding")
    func pageBookmarkLifecycleAndBackwardCompatibility() throws {
        let t0 = Date(timeIntervalSince1970: 1000)
        let t1 = Date(timeIntervalSince1970: 2000)
        var page = Page(title: "Research Paper", createdAt: t0, updatedAt: t0)
        #expect(page.isBookmarked == false)

        page.toggleBookmark(now: t1)
        #expect(page.isBookmarked == true)
        #expect(page.updatedAt == t1)

        page.setBookmarked(false, now: t1.addingTimeInterval(10))
        #expect(page.isBookmarked == false)

        // Encoding round-trip with bookmark true
        page.setBookmarked(true)
        let encoder = JSONEncoder()
        let data = try encoder.encode(page)
        let decoded = try JSONDecoder().decode(Page.self, from: data)
        #expect(decoded.isBookmarked == true)
        #expect(decoded.title == "Research Paper")

        // Backward compatibility: decoding legacy v1 JSON without `isBookmarked` key
        let legacyJSON = """
        {
            "id": "\(UUID().uuidString)",
            "title": "Legacy Page Without Bookmark",
            "createdAt": 1000,
            "updatedAt": 1000
        }
        """.data(using: .utf8)!
        let legacyPage = try JSONDecoder().decode(Page.self, from: legacyJSON)
        #expect(legacyPage.isBookmarked == false)
        #expect(legacyPage.title == "Legacy Page Without Bookmark")
    }

    @Test("PaperType.lined uses a non-hamburger lined-paper SF Symbol and all PaperType icons resolve on iPadOS")
    func paperTypeSystemImageNamesResolve() {
        #expect(PaperType.lined.systemImageName == "text.page")
        #expect(PaperType.lined.systemImageName != "lines.measurement.horizontal")
        #expect(PaperType.lined.systemImageName != "line.3.horizontal")

        for paper in PaperType.allCases {
            #expect(UIImage(systemName: paper.systemImageName) != nil)
        }
    }

    @Test("Exact fit-width zoom maps page width directly to viewport width across portrait, landscape, resize, and invalid inputs")
    func exactFitWidthZoomScaleAcrossSizes() {
        let testWidths: [CGFloat] = [200, 320, 768, 1024, 1366, 2048]
        for width in testWidths {
            let scale = PageGeometry.exactFitWidthZoomScale(forViewportWidth: width)
            #expect(abs(scale * PageGeometry.a4Width - width) < 0.0001)
        }

        // Degenerate / non-finite widths safely fall back to 1.0
        #expect(PageGeometry.exactFitWidthZoomScale(forViewportWidth: 0) == 1.0)
        #expect(PageGeometry.exactFitWidthZoomScale(forViewportWidth: -500) == 1.0)
        #expect(PageGeometry.exactFitWidthZoomScale(forViewportWidth: .nan) == 1.0)
        #expect(PageGeometry.exactFitWidthZoomScale(forViewportWidth: .infinity) == 1.0)

        // Resolved zoom bounds guarantee max >= min even for ultra-wide displays
        let normalBounds = PageGeometry.resolvedZoomBounds(forViewportWidth: 1024, maximumZoomScale: 5.0)
        #expect(abs(normalBounds.min - (1024.0 / PageGeometry.a4Width)) < 0.0001)
        #expect(normalBounds.max == 5.0)

        let ultraWideBounds = PageGeometry.resolvedZoomBounds(forViewportWidth: 3500, maximumZoomScale: 5.0)
        #expect(abs(ultraWideBounds.min - (3500.0 / PageGeometry.a4Width)) < 0.0001)
        #expect(ultraWideBounds.max == ultraWideBounds.min)
    }

    @Test("Viewport resize preserves fit-width or clamps zoomed scale and preserves page center")
    func zoomScaleAndCenterPreservationOnResize() {
        let portraitSize = CGSize(width: 1024, height: 1366)
        let landscapeSize = CGSize(width: 1366, height: 1024)
        let splitSize = CGSize(width: 500, height: 1024)

        let portraitFit = PageGeometry.exactFitWidthZoomScale(forViewportWidth: portraitSize.width)
        let landscapeFit = PageGeometry.exactFitWidthZoomScale(forViewportWidth: landscapeSize.width)
        let splitFit = PageGeometry.exactFitWidthZoomScale(forViewportWidth: splitSize.width)

        // 1. Tracking fit-width follows viewport width across rotation and Split View resize
        #expect(
            PageGeometry.zoomScaleAfterViewportResize(
                previousZoomScale: portraitFit,
                previousFitWidthScale: portraitFit,
                newFitWidthScale: landscapeFit,
                wasAtFitWidth: true
            ) == landscapeFit
        )
        #expect(
            PageGeometry.zoomScaleAfterViewportResize(
                previousZoomScale: landscapeFit,
                previousFitWidthScale: landscapeFit,
                newFitWidthScale: splitFit,
                wasAtFitWidth: true
            ) == splitFit
        )

        // 2. Zoomed in beyond new fit-width preserves zoom scale
        #expect(
            PageGeometry.zoomScaleAfterViewportResize(
                previousZoomScale: 3.0,
                previousFitWidthScale: portraitFit,
                newFitWidthScale: landscapeFit,
                wasAtFitWidth: false
            ) == 3.0
        )

        // 3. Zoomed in slightly in portrait clamps up to landscape fit-width so page never shrinks below fit-width
        #expect(
            PageGeometry.zoomScaleAfterViewportResize(
                previousZoomScale: 2.0,
                previousFitWidthScale: portraitFit,
                newFitWidthScale: landscapeFit,
                wasAtFitWidth: false
            ) == landscapeFit
        )

        // 4. Preserved center keeps a mid-page focal point centered when zoomed in
        let centerInPage = CGPoint(x: 300, y: 420)
        let offset = PageGeometry.contentOffsetForPreservedCenter(
            previousCenterInPage: centerInPage,
            newZoomScale: 3.0,
            newViewportSize: landscapeSize,
            horizontalInset: 0,
            verticalInset: PageGeometry.viewportPadding
        )
        let resultingCenterX = (offset.x + landscapeSize.width * 0.5) / 3.0
        let resultingCenterY = (offset.y + landscapeSize.height * 0.5) / 3.0
        #expect(abs(resultingCenterX - centerInPage.x) < 0.01)
        #expect(abs(resultingCenterY - centerInPage.y) < 0.01)

        // 5. Center near top-left clamps to valid scroll minimum (-inset)
        let clampedTop = PageGeometry.contentOffsetForPreservedCenter(
            previousCenterInPage: CGPoint(x: 10, y: 10),
            newZoomScale: landscapeFit,
            newViewportSize: landscapeSize,
            horizontalInset: 0,
            verticalInset: PageGeometry.viewportPadding
        )
        #expect(clampedTop.x == 0)
        #expect(clampedTop.y == -PageGeometry.viewportPadding)
    }
}
