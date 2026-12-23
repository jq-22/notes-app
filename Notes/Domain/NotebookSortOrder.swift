//
//  NotebookSortOrder.swift
//  Notes
//
//  Responsibility: Library sort options (user-approved redesign, Stage 1).
//  Default is most recently edited. Pure value type; tested in NotebookSortOrderTests.
//

import Foundation

public enum NotebookSortOrder: String, CaseIterable, Identifiable, Sendable {
    case dateEdited
    case dateCreated
    case alphabetical

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dateEdited: return "Date Edited"
        case .dateCreated: return "Date Created"
        case .alphabetical: return "Alphabetical"
        }
    }

    public var systemImageName: String {
        switch self {
        case .dateEdited: return "clock.arrow.circlepath"
        case .dateCreated: return "calendar"
        case .alphabetical: return "textformat.abc"
        }
    }

    /// Returns notebooks in this order. Date orders are newest first;
    /// ties break alphabetically (case-insensitive), then by id for stability.
    public func sorted(_ notebooks: [Notebook]) -> [Notebook] {
        notebooks.sorted { lhs, rhs in
            switch self {
            case .dateEdited where lhs.updatedAt != rhs.updatedAt:
                return lhs.updatedAt > rhs.updatedAt
            case .dateCreated where lhs.createdAt != rhs.createdAt:
                return lhs.createdAt > rhs.createdAt
            default:
                break
            }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }
}
