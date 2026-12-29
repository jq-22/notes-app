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

/// Front-cover design chosen at creation (changeable later from the library).
/// Raw values are persisted in notebooks.json — do not rename cases.
/// The retired "geometric" (diagonal cross) raw value decodes to `.arcs`.
public enum NotebookCoverStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case plain
    case arcs
    case offsetSquares
    case bauhaus
    case minimalLine
    case grid

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .plain: return "Plain"
        case .arcs: return "Arcs"
        case .offsetSquares: return "Squares"
        case .bauhaus: return "Bauhaus"
        case .minimalLine: return "Minimal Line"
        case .grid: return "Grid"
        }
    }

    /// Resolves a persisted raw value, migrating the retired diagonal-cross
    /// "geometric" cover to Arcs. Unknown values return nil so callers can
    /// fall back tolerantly instead of failing to load the library.
    public init?(persistedRawValue: String) {
        if persistedRawValue == "geometric" {
            self = .arcs
        } else if let style = NotebookCoverStyle(rawValue: persistedRawValue) {
            self = style
        } else {
            return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        guard let style = NotebookCoverStyle(persistedRawValue: rawValue) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath,
                                      debugDescription: "Unknown cover style: \(rawValue)"))
        }
        self = style
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// Cover derived from the notebook id, for notebooks saved before cover
    /// choice existed. Stable for a given id across launches.
    public static func deterministic(for id: UUID) -> NotebookCoverStyle {
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        let index = Int(bytes.reduce(0) { $0 &+ UInt16($1) }) % allCases.count
        return allCases[index]
    }
}

public struct Notebook: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var defaultPaperType: PaperType
    public var sections: [NoteSection]
    public let createdAt: Date
    public var updatedAt: Date
    /// Whether the user has marked this notebook as a favourite (library Favourites filter).
    public var isFavourite: Bool
    /// Front-cover design shown in the library grid.
    public var coverStyle: NotebookCoverStyle
    /// User-drawn front-cover ink (`PKDrawing` data in the fixed
    /// 576×800 cover coordinate space), drawn over the cover art.
    /// Nil for notebooks that have never had their cover drawn on.
    public var coverDrawingData: Data?

    /// Total pages across all sections.
    public var pageCount: Int { sections.reduce(0) { $0 + $1.pages.count } }

    private enum CodingKeys: String, CodingKey {
        case id, title, defaultPaperType, sections, createdAt, updatedAt, isFavourite, coverStyle, coverDrawingData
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
        // Legacy notebooks.json has no coverStyle: fall back to the
        // deterministic cover for this id. The retired "geometric" cover
        // migrates to Arcs; unknown future raw values fall back the same
        // way rather than failing.
        let rawCoverStyle = try container.decodeIfPresent(String.self, forKey: .coverStyle)
        coverStyle = rawCoverStyle.flatMap(NotebookCoverStyle.init(persistedRawValue:))
            ?? NotebookCoverStyle.deterministic(for: id)
        // Legacy notebooks.json has no cover drawing: nil.
        coverDrawingData = try container.decodeIfPresent(Data.self, forKey: .coverDrawingData)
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
        try container.encode(coverStyle, forKey: .coverStyle)
        try container.encodeIfPresent(coverDrawingData, forKey: .coverDrawingData)
    }

    public init(
        id: UUID = UUID(),
        title: String = "Untitled Notebook",
        defaultPaperType: PaperType = .lined,
        sections: [NoteSection] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isFavourite: Bool = false,
        coverStyle: NotebookCoverStyle? = nil,
        coverDrawingData: Data? = nil
    ) {
        self.id = id
        self.title = Self.sanitizedTitle(title)
        self.defaultPaperType = defaultPaperType
        self.sections = sections
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isFavourite = isFavourite
        self.coverStyle = coverStyle ?? NotebookCoverStyle.deterministic(for: id)
        self.coverDrawingData = coverDrawingData
    }

    public mutating func setFavourite(_ favourite: Bool) {
        // Favouriting is library organisation, not an edit: updatedAt is untouched
        // so Date Edited sorting reflects content changes only.
        isFavourite = favourite
    }

    public mutating func setCoverStyle(_ style: NotebookCoverStyle, now: Date = Date()) {
        coverStyle = style
        updatedAt = now
    }

    public mutating func setCoverDrawingData(_ data: Data?, now: Date = Date()) {
        coverDrawingData = data
        updatedAt = now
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
