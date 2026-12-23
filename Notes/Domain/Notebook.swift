//
//  Notebook.swift
//  Notes
//
//  Responsibility: Root aggregate value type representing a Notebook containing ordered Sections and a default PaperType.
//  Every Notebook, NoteSection, and Page has a permanent UUID.
//  Dependencies: Foundation, NoteSection, Page, PaperType.
//  Errors: Mutations with unknown UUIDs are safe no-ops.
//  Tested in: NotesTests/Domain/NotebookHierarchyTests.swift
//

import Foundation

public struct Notebook: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var defaultPaperType: PaperType
    public var sections: [NoteSection]
    public let createdAt: Date
    public var updatedAt: Date
    /// Whether the user has marked this notebook as a favourite (library Favourites filter).
    public var isFavourite: Bool

    /// Total pages across all sections.
    public var pageCount: Int { sections.reduce(0) { $0 + $1.pages.count } }

    private enum CodingKeys: String, CodingKey {
        case id, title, defaultPaperType, sections, createdAt, updatedAt, isFavourite
    }

    /// Tolerant decoding: notebooks.json written before `isFavourite` (or the
    /// date fields) existed must still load, with sensible defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = Self.sanitizedTitle(try container.decode(String.self, forKey: .title))
        defaultPaperType = try container.decodeIfPresent(PaperType.self, forKey: .defaultPaperType) ?? .lined
        sections = try container.decodeIfPresent([NoteSection].self, forKey: .sections) ?? []
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        isFavourite = try container.decodeIfPresent(Bool.self, forKey: .isFavourite) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(defaultPaperType, forKey: .defaultPaperType)
        try container.encode(sections, forKey: .sections)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(isFavourite, forKey: .isFavourite)
    }

    public init(
        id: UUID = UUID(),
        title: String = "Untitled Notebook",
        defaultPaperType: PaperType = .lined,
        sections: [NoteSection] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isFavourite: Bool = false
    ) {
        self.id = id
        self.title = Self.sanitizedTitle(title)
        self.defaultPaperType = defaultPaperType
        self.sections = sections
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isFavourite = isFavourite
    }

    public mutating func setFavourite(_ favourite: Bool) {
        // Favouriting is library organisation, not an edit: updatedAt is untouched
        // so Date Edited sorting reflects content changes only.
        isFavourite = favourite
    }

    public mutating func rename(to newTitle: String, now: Date = Date()) {
        self.title = Self.sanitizedTitle(newTitle)
        self.updatedAt = now
    }

    public mutating func setDefaultPaperType(_ paperType: PaperType, now: Date = Date()) {
        self.defaultPaperType = paperType
        self.updatedAt = now
    }

    @discardableResult
    public mutating func addSection(title: String? = nil, now: Date = Date()) -> NoteSection {
        let nextNumber = sections.count + 1
        let resolvedTitle = title ?? "Section \(nextNumber)"
        let initialPage = Page(title: "Page 1", paperTypeOverride: nil, createdAt: now, updatedAt: now)
        let section = NoteSection(
            title: resolvedTitle,
            pages: [initialPage],
            createdAt: now,
            updatedAt: now
        )
        sections.append(section)
        updatedAt = now
        return section
    }

    @discardableResult
    public mutating func deleteSection(id sectionID: UUID, now: Date = Date()) -> NoteSection? {
        guard let index = sections.firstIndex(where: { $0.id == sectionID }) else {
            return nil
        }
        let removed = sections.remove(at: index)
        updatedAt = now
        return removed
    }

    public mutating func moveSections(fromOffsets source: IndexSet, toOffset destination: Int, now: Date = Date()) {
        sections.moveElements(fromOffsets: source, toOffset: destination)
        updatedAt = now
    }

    public static func sanitizedTitle(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Notebook" : trimmed
    }
}
