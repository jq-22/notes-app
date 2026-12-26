//
//  NotebookSortOrderTests.swift
//  NotesTests
//
//  Stage 1 redesign: library sorting, favourite flag, tolerant decoding.
//

import Foundation
import Testing
@testable import Notes

struct NotebookSortOrderTests {
    private func notebook(
        _ title: String,
        created: TimeInterval,
        edited: TimeInterval,
        favourite: Bool = false
    ) -> Notebook {
        Notebook(
            title: title,
            createdAt: Date(timeIntervalSince1970: created),
            updatedAt: Date(timeIntervalSince1970: edited),
            isFavourite: favourite
        )
    }

    @Test func dateEditedSortsNewestFirstByDefault() {
        let old = notebook("Old", created: 300, edited: 100)
        let recent = notebook("Recent", created: 100, edited: 300)
        let middle = notebook("Middle", created: 200, edited: 200)
        let sorted = NotebookSortOrder.dateEdited.sorted([old, recent, middle])
        #expect(sorted.map(\.title) == ["Recent", "Middle", "Old"])
    }

    @Test func dateCreatedSortsNewestFirst() {
        let a = notebook("A", created: 100, edited: 999)
        let b = notebook("B", created: 300, edited: 100)
        let c = notebook("C", created: 200, edited: 500)
        let sorted = NotebookSortOrder.dateCreated.sorted([a, b, c])
        #expect(sorted.map(\.title) == ["B", "C", "A"])
    }

    @Test func alphabeticalIsCaseInsensitive() {
        let sorted = NotebookSortOrder.alphabetical.sorted([
            notebook("biology", created: 1, edited: 1),
            notebook("Art", created: 2, edited: 2),
            notebook("Chemistry", created: 3, edited: 3),
        ])
        #expect(sorted.map(\.title) == ["Art", "biology", "Chemistry"])
    }

    @Test func dateTiesBreakAlphabetically() {
        let sorted = NotebookSortOrder.dateEdited.sorted([
            notebook("Zulu", created: 1, edited: 100),
            notebook("Alpha", created: 2, edited: 100),
        ])
        #expect(sorted.map(\.title) == ["Alpha", "Zulu"])
    }

    @Test func legacyJSONWithoutFavouriteOrDatesStillDecodes() throws {
        let id = UUID()
        let json = """
        [{"id":"\(id.uuidString)","title":"Legacy","defaultPaperType":"lined","sections":[]}]
        """
        let decoded = try JSONDecoder().decode([Notebook].self, from: Data(json.utf8))
        #expect(decoded.count == 1)
        #expect(decoded[0].title == "Legacy")
        #expect(decoded[0].isFavourite == false)
        #expect(decoded[0].createdAt == .distantPast)
        #expect(decoded[0].updatedAt == .distantPast)
    }

    @Test func favouriteRoundTripsAndDoesNotTouchEditedDate() throws {
        var nb = notebook("Fav", created: 10, edited: 20)
        nb.setFavourite(true)
        #expect(nb.isFavourite)
        #expect(nb.updatedAt == Date(timeIntervalSince1970: 20))
        let data = try JSONEncoder().encode(nb)
        let decoded = try JSONDecoder().decode(Notebook.self, from: data)
        #expect(decoded.isFavourite)
        #expect(decoded == nb)
    }

    @Test func legacyJSONWithoutCoverStyleDecodesToDeterministicCover() throws {
        let id = UUID()
        let json = """
        [{"id":"\(id.uuidString)","title":"Legacy","defaultPaperType":"lined","sections":[]}]
        """
        let decoded = try JSONDecoder().decode([Notebook].self, from: Data(json.utf8))
        #expect(decoded[0].coverStyle == NotebookCoverStyle.deterministic(for: id))
    }

    @Test func unknownCoverStyleFallsBackToDeterministicCover() throws {
        let id = UUID()
        let json = """
        [{"id":"\(id.uuidString)","title":"Future","defaultPaperType":"lined","sections":[],"coverStyle":"holographic"}]
        """
        let decoded = try JSONDecoder().decode([Notebook].self, from: Data(json.utf8))
        #expect(decoded[0].coverStyle == NotebookCoverStyle.deterministic(for: id))
    }

    @Test func retiredGeometricCoverDecodesToArcs() throws {
        let id = UUID()
        let json = """
        [{"id":"\(id.uuidString)","title":"Cross","defaultPaperType":"lined","sections":[],"coverStyle":"geometric"}]
        """
        let decoded = try JSONDecoder().decode([Notebook].self, from: Data(json.utf8))
        #expect(decoded[0].coverStyle == .arcs)
        // Re-encoding writes the new raw value, completing the migration.
        let reencoded = try JSONDecoder().decode(Notebook.self, from: JSONEncoder().encode(decoded[0]))
        #expect(reencoded.coverStyle == .arcs)
    }

    @Test func coverStyleChoicesAreTheSixApprovedDesigns() {
        #expect(NotebookCoverStyle.allCases.map(\.displayName)
            == ["Plain", "Arcs", "Squares", "Bauhaus", "Minimal Line", "Grid"])
    }

    @Test func chosenCoverStyleRoundTrips() throws {
        for style in NotebookCoverStyle.allCases {
            let nb = Notebook(title: "Cover", coverStyle: style)
            #expect(nb.coverStyle == style)
            let decoded = try JSONDecoder().decode(Notebook.self, from: JSONEncoder().encode(nb))
            #expect(decoded.coverStyle == style)
            #expect(decoded == nb)
        }
    }

    @Test func defaultCoverStyleIsDeterministicForID() {
        let id = UUID()
        #expect(Notebook(id: id, title: "A").coverStyle == NotebookCoverStyle.deterministic(for: id))
        #expect(Notebook(id: id, title: "B").coverStyle == Notebook(id: id, title: "A").coverStyle)
        // Stable across repeated calls, and spread across all six designs.
        var seen: Set<NotebookCoverStyle> = []
        for value in 0..<12 {
            let candidate = UUID(uuidString: String(format: "%08x-0000-0000-0000-000000000000", value))!
            #expect(NotebookCoverStyle.deterministic(for: candidate)
                == NotebookCoverStyle.deterministic(for: candidate))
            seen.insert(NotebookCoverStyle.deterministic(for: candidate))
        }
        #expect(seen == Set(NotebookCoverStyle.allCases))
    }

    @Test func setCoverStyleUpdatesStyleAndEditedDate() {
        var nb = notebook("Cover", created: 10, edited: 20)
        nb.setCoverStyle(.grid, now: Date(timeIntervalSince1970: 30))
        #expect(nb.coverStyle == .grid)
        #expect(nb.updatedAt == Date(timeIntervalSince1970: 30))
    }

    @Test func pageCountSumsSections() {
        var nb = notebook("Counts", created: 1, edited: 1)
        nb.addSection()
        nb.addSection()
        #expect(nb.sections.count == 2)
        #expect(nb.pageCount == 2)
    }
}
