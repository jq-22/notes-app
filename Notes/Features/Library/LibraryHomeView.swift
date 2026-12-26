//
//  LibraryHomeView.swift
//  Notes
//
//  Responsibility: Stage 1 redesign landing screen — slim monochrome sidebar
//  (Library / Favourites / Shared / Trash / Settings; no Recents) and a
//  notebook-cover grid with icon search and sort (Date edited default /
//  Date created / A–Z). Opening a notebook hands back to the existing
//  sections/pages/editor flow in LibraryRootView.
//  Dependencies: SwiftUI, Domain, DesignSystem, LibraryViewModel.
//

import SwiftUI

public struct LibraryHomeView: View {
    @Bindable var viewModel: LibraryViewModel
    var onOpenNotebook: (UUID) -> Void
    var onRenameNotebook: (Notebook) -> Void
    var onDeleteNotebook: (Notebook) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("Notes.librarySortOrder") private var sortOrderRaw: String = NotebookSortOrder.dateEdited.rawValue
    @AppStorage(AppearancePreference.defaultsKey)
    private var appearanceRaw: String = AppearancePreference.system.rawValue
    @State private var destination: Destination = .library
    @State private var searchText: String = ""
    @State private var isNewNotebookPresented: Bool = false
    @State private var coverEditorNotebook: Notebook?
    @State private var isSearchExpanded: Bool = false
    @FocusState private var searchFocused: Bool

    private enum Destination: String, CaseIterable, Identifiable {
        case library, favourites, shared, trash, settings
        var id: String { rawValue }
        var title: String {
            switch self {
            case .library: return "Library"
            case .favourites: return "Favourites"
            case .shared: return "Shared"
            case .trash: return "Trash"
            case .settings: return "Settings"
            }
        }
        var systemImage: String {
            switch self {
            case .library: return "books.vertical"
            case .favourites: return "star"
            case .shared: return "person.2"
            case .trash: return "trash"
            case .settings: return "gearshape"
            }
        }
    }

    private var sortOrder: NotebookSortOrder {
        NotebookSortOrder(rawValue: sortOrderRaw) ?? .dateEdited
    }

    public init(
        viewModel: LibraryViewModel,
        onOpenNotebook: @escaping (UUID) -> Void,
        onRenameNotebook: @escaping (Notebook) -> Void,
        onDeleteNotebook: @escaping (Notebook) -> Void
    ) {
        self.viewModel = viewModel
        self.onOpenNotebook = onOpenNotebook
        self.onRenameNotebook = onRenameNotebook
        self.onDeleteNotebook = onDeleteNotebook
    }

    public var body: some View {
        GeometryReader { geo in
            // Portrait / narrow widths collapse the sidebar to an icon rail.
            let isCompact = geo.size.width < 760
            HStack(spacing: 0) {
                sidebar(compact: isCompact)
                    .frame(width: isCompact ? 76 : Theme.Metrics.sidebarWidth)
            Rectangle()
                .fill(Theme.Ink.hairline)
                .frame(width: Theme.Metrics.hairlineWidth)
                mainContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.Ink.paper)
        .sheet(isPresented: $isNewNotebookPresented) {
            NewNotebookSheet(viewModel: viewModel) { notebook in
                isNewNotebookPresented = false
                onOpenNotebook(notebook.id)
            }
        }
        .sheet(item: $coverEditorNotebook) { notebook in
            CoverEditorSheet(viewModel: viewModel, notebook: notebook)
        }
    }

    // MARK: - Sidebar

    private func sidebar(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                Text(compact ? "N" : "Notes")
                    .font(Theme.Typography.wordmark)
                    .tracking(2)
                if !compact {
                    Text("BY JQ")
                        .font(Theme.Typography.eyebrow)
                        .tracking(3)
                        .foregroundStyle(Theme.Ink.secondary)
                }
            }
            .padding(.horizontal, compact ? Theme.Spacing.medium : Theme.Spacing.large)
            .padding(.top, Theme.Spacing.xLarge)
            .padding(.bottom, Theme.Spacing.large)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Notes by JQ")

            ForEach(Destination.allCases.filter { $0 != .settings }) { item in
                sidebarRow(item, compact: compact)
            }

            Spacer()

            sidebarRow(.settings, compact: compact)
                .padding(.bottom, Theme.Spacing.large)
        }
        .background(Theme.Ink.surface.opacity(0.55))
    }

    private func sidebarRow(_ item: Destination, compact: Bool) -> some View {
        let isSelected = destination == item
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                destination = item
            }
        } label: {
            HStack(spacing: Theme.Spacing.medium) {
                Image(systemName: item.systemImage)
                    .frame(width: 22)
                if !compact {
                    Text(item.title)
                        .font(Theme.Typography.sidebarRow)
                    Spacer()
                }
            }
            .foregroundStyle(Theme.Ink.primary)
            .padding(.horizontal, compact ? Theme.Spacing.medium : Theme.Spacing.large)
            .padding(.vertical, Theme.Spacing.small + 2)
            .background(isSelected ? Theme.Ink.primary.opacity(0.10) : Color.clear)
            .overlay(alignment: .leading) {
                if isSelected {
                    Rectangle()
                        .fill(Theme.Ink.primary)
                        .frame(width: 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Main content

    @ViewBuilder
    private var mainContent: some View {
        switch destination {
        case .library:
            notebookGrid(
                title: "All Notebooks",
                notebooks: filtered(viewModel.notebooks),
                emptyTitle: "No Notebooks Yet",
                emptyMessage: "Tap + to create one."
            )
        case .favourites:
            notebookGrid(
                title: "Favourites",
                notebooks: filtered(viewModel.notebooks.filter(\.isFavourite)),
                emptyTitle: "No Favourites",
                emptyMessage: "Long-press a cover to favourite it."
            )
        case .shared:
            placeholder(
                title: "Shared",
                systemImage: "person.2",
                message: "Coming later."
            )
        case .trash:
            placeholder(
                title: "Trash",
                systemImage: "trash",
                message: "Coming later."
            )
        case .settings:
            settings
        }
    }

    private func filtered(_ notebooks: [Notebook]) -> [Notebook] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = query.isEmpty
            ? notebooks
            : notebooks.filter { $0.title.localizedCaseInsensitiveContains(query) }
        return sortOrder.sorted(matching)
    }

    private func notebookGrid(title: String, notebooks: [Notebook], emptyTitle: String, emptyMessage: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Theme.Spacing.medium) {
                searchControl
                Text(title)
                    .font(Theme.Typography.screenTitle)
                Spacer()
                sortMenu
                Button {
                    isNewNotebookPresented = true
                } label: {
                    Image(systemName: "plus")
                        .font(.headline.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .background(Theme.Ink.filled, in: Circle())
                        .foregroundStyle(Theme.Ink.onFilled)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New Notebook")
                .help("New Notebook")
            }
            .padding(.horizontal, Theme.Spacing.xLarge)
            .padding(.top, Theme.Spacing.xLarge)
            .padding(.bottom, Theme.Spacing.large)

            if notebooks.isEmpty {
                emptyState(title: emptyTitle, message: searchText.isEmpty ? emptyMessage : "No notebooks match \"\(searchText)\".")
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: Theme.Metrics.gridMinimumCoverWidth), spacing: Theme.Spacing.large)],
                        alignment: .leading,
                        spacing: Theme.Spacing.xLarge
                    ) {
                        ForEach(notebooks) { notebook in
                            NotebookCoverView(notebook: notebook)
                                .onTapGesture { onOpenNotebook(notebook.id) }
                                .contextMenu { coverMenu(for: notebook) }
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel("\(notebook.title), \(notebook.sections.count) sections, \(notebook.pageCount) pages\(notebook.isFavourite ? ", favourite" : "")")
                                .accessibilityAddTraits(.isButton)
                        }
                        newNotebookTile
                    }
                    .padding(.horizontal, Theme.Spacing.xLarge)
                    .padding(.bottom, Theme.Spacing.xLarge)
                }
            }
        }
    }

    /// Small search icon at the left of the header line; tap expands it
    /// into a field, clearing/closing collapses it back to the icon.
    @ViewBuilder
    private var searchControl: some View {
        if isSearchExpanded {
            HStack(spacing: Theme.Spacing.small) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.Ink.secondary)
                TextField("Search", text: $searchText)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .focused($searchFocused)
                    .accessibilityLabel("Search notebooks")
                Button {
                    searchText = ""
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        isSearchExpanded = false
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.Ink.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close search")
            }
            .padding(.horizontal, Theme.Spacing.medium)
            .frame(width: 260, height: 40)
            .overlay(
                Capsule()
                    .stroke(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth)
            )
            .transition(.opacity)
        } else {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    isSearchExpanded = true
                }
                searchFocused = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .foregroundStyle(Theme.Ink.primary)
                    .overlay(
                        Circle()
                            .stroke(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search notebooks")
            .help("Search")
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: $sortOrderRaw) {
                ForEach(NotebookSortOrder.allCases) { order in
                    Label(order.displayName, systemImage: order.systemImageName)
                        .tag(order.rawValue)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.headline)
                .frame(width: 40, height: 40)
                .foregroundStyle(Theme.Ink.primary)
                .overlay(
                    Circle()
                        .stroke(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth)
                )
        }
        .accessibilityLabel("Sort notebooks, currently \(sortOrder.displayName)")
        .help("Sort: \(sortOrder.displayName)")
    }

    /// Bare plus only, same height as the covers beside it (user spec, 2026-12-23).
    private var newNotebookTile: some View {
        Button {
            isNewNotebookPresented = true
        } label: {
            ZStack {
                Color.clear
                Image(systemName: "plus")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(Theme.Ink.secondary)
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(Theme.Metrics.coverAspectRatio, contentMode: .fit)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Metrics.coverCornerRadius)
                    .stroke(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(Theme.Ink.dashedOutline)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New Notebook")
    }

    @ViewBuilder
    private func coverMenu(for notebook: Notebook) -> some View {
        Button {
            onOpenNotebook(notebook.id)
        } label: {
            Label("Open", systemImage: "book.closed")
        }
        Button {
            viewModel.setNotebookFavourite(id: notebook.id, isFavourite: !notebook.isFavourite)
        } label: {
            Label(
                notebook.isFavourite ? "Remove from Favourites" : "Favourite",
                systemImage: notebook.isFavourite ? "star.slash" : "star"
            )
        }
        Button {
            onRenameNotebook(notebook)
        } label: {
            Label("Rename Notebook", systemImage: "pencil")
        }
        Button {
            coverEditorNotebook = notebook
        } label: {
            Label("Edit Cover", systemImage: "scribble")
        }
        Menu {
            ForEach(PaperType.allCases) { paper in
                Button {
                    viewModel.setNotebookDefaultPaperType(id: notebook.id, to: paper)
                } label: {
                    if notebook.defaultPaperType == paper {
                        Label(paper.displayName, systemImage: "checkmark")
                    } else {
                        Label(paper.displayName, systemImage: paper.systemImageName)
                    }
                }
            }
        } label: {
            Label("Default Paper (\(notebook.defaultPaperType.displayName))", systemImage: notebook.defaultPaperType.systemImageName)
        }
        Menu {
            ForEach(NotebookCoverStyle.allCases) { style in
                Button {
                    viewModel.setNotebookCoverStyle(id: notebook.id, to: style)
                } label: {
                    if notebook.coverStyle == style {
                        Label(style.displayName, systemImage: "checkmark")
                    } else {
                        Text(style.displayName)
                    }
                }
            }
        } label: {
            Label("Cover (\(notebook.coverStyle.displayName))", systemImage: "book.closed")
        }
        Divider()
        Button(role: .destructive) {
            onDeleteNotebook(notebook)
        } label: {
            Label("Delete Notebook", systemImage: "trash")
        }
    }

    private func emptyState(title: String, message: String) -> some View {
        VStack(spacing: Theme.Spacing.medium) {
            Spacer()
            Image(systemName: "books.vertical")
                .font(.largeTitle)
                .foregroundStyle(Theme.Ink.secondary)
            Text(title)
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.Ink.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.xLarge)
    }

    private func placeholder(title: String, systemImage: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Theme.Typography.screenTitle)
                .padding(.horizontal, Theme.Spacing.xLarge)
                .padding(.top, Theme.Spacing.xLarge)
            VStack(spacing: Theme.Spacing.medium) {
                Spacer()
                Image(systemName: systemImage)
                    .font(.largeTitle)
                    .foregroundStyle(Theme.Ink.secondary)
                Text("Nothing Here Yet")
                    .font(.title3.weight(.semibold))
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.Ink.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .padding(Theme.Spacing.xLarge)
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(Theme.Typography.screenTitle)
                .padding(.horizontal, Theme.Spacing.xLarge)
                .padding(.top, Theme.Spacing.xLarge)
                .padding(.bottom, Theme.Spacing.large)

            Form {
                Section("Appearance") {
                    Picker("Appearance", selection: $appearanceRaw) {
                        ForEach(AppearancePreference.allCases) { appearance in
                            Text(appearance.displayName).tag(appearance.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Section("Writing") {
                    Toggle("Scribble to Erase", isOn: $viewModel.isScribbleToEraseEnabled)
                        .toggleStyle(.monochrome)
                }
                Section("Pen") {
                    penPresetSteppers
                }
                Section("Highlighter") {
                    presetSteppers(
                        tool: .highlighter,
                        range: DrawingToolState.highlighterWidthRange,
                        step: 1
                    )
                }
                Section("Rubber") {
                    presetSteppers(tool: .eraser, range: DrawingToolState.eraserWidthRange, step: 1)
                }
                Section("Library") {
                    Picker("Sort", selection: $sortOrderRaw) {
                        ForEach(NotebookSortOrder.allCases) { order in
                            Text(order.displayName).tag(order.rawValue)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    /// Three editable preset values (S / M / L) for one tool.
    @ViewBuilder
    private func presetSteppers(
        tool: DrawingToolKind,
        range: ClosedRange<CGFloat>,
        step: CGFloat
    ) -> some View {
        ForEach(Array(viewModel.toolSizePresets.sizes(for: tool).enumerated()), id: \.offset) { index, size in
            Stepper(
                value: Binding(
                    get: { viewModel.toolSizePresets.sizes(for: tool)[index] },
                    set: { viewModel.toolSizePresets.setSize($0, for: tool, at: index) }
                ),
                in: range,
                step: step
            ) {
                HStack {
                    Text(["S", "M", "L"][index])
                    Spacer()
                    Text("\(size == size.rounded() ? String(Int(size)) : String(format: "%.1f", size)) pt")
                        .foregroundStyle(Theme.Ink.secondary)
                        .monospacedDigit()
                }
            }
        }
    }

    /// Pen presets step by 0.1 pt from 0.1 to 2.0, then by 1 pt, so
    /// they get − value + buttons instead of a fixed-step Stepper.
    @ViewBuilder
    private var penPresetSteppers: some View {
        ForEach(Array(viewModel.toolSizePresets.sizes(for: .pen).enumerated()), id: \.offset) { index, size in
            HStack {
                Text(["S", "M", "L"][index])
                Spacer()
                Button {
                    viewModel.toolSizePresets.setSize(
                        DrawingToolState.penWidthSteppingDown(from: size),
                        for: .pen,
                        at: index
                    )
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 36, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(size <= DrawingToolState.widthRange.lowerBound)
                .accessibilityLabel("Decrease pen preset \(["S", "M", "L"][index])")
                Text("\(size == size.rounded() ? String(Int(size)) : String(format: "%.1f", size)) pt")
                    .foregroundStyle(Theme.Ink.secondary)
                    .monospacedDigit()
                    .frame(width: 52)
                Button {
                    viewModel.toolSizePresets.setSize(
                        DrawingToolState.penWidthSteppingUp(from: size),
                        for: .pen,
                        at: index
                    )
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 36, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(size >= DrawingToolState.widthRange.upperBound)
                .accessibilityLabel("Increase pen preset \(["S", "M", "L"][index])")
            }
        }
    }
}

// MARK: - Notebook cover

/// Monochrome cover designs (plain / arcs / squares / bauhaus / minimal
/// line / grid). The style is chosen at creation and stored on the
/// notebook; notebooks from before cover choice decode to their
/// deterministic cover.
private struct NotebookCoverView: View {
    let notebook: Notebook

    var body: some View {
        // No captions below the cover: the name is printed on the front
        // cover itself, over any user-drawn cover ink.
        ZStack {
            NotebookCoverArt(style: notebook.coverStyle)
            NotebookCoverDrawingView(data: notebook.coverDrawingData)
            NotebookCoverTitleView(title: notebook.title)
        }
            .aspectRatio(Theme.Metrics.coverAspectRatio, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .background(Theme.Ink.surface.opacity(0.65))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Metrics.coverCornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Metrics.coverCornerRadius)
                    .stroke(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth)
            )
            .overlay(alignment: .topTrailing) {
                if notebook.isFavourite {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.Ink.primary)
                        .padding(Theme.Spacing.small)
                }
            }
            .contentShape(Rectangle())
    }

}

/// Cover artwork shared by the library grid, creation-sheet previews
/// and the cover editor. `title` is printed on the front cover;
/// callers layering drawn ink pass nil and overlay
/// `NotebookCoverTitleView` above the ink instead.
struct NotebookCoverArt: View {
    let style: NotebookCoverStyle
    var title: String? = nil

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .topLeading) {
                // Spine
                Rectangle()
                    .fill(Theme.Ink.primary.opacity(0.14))
                    .frame(width: max(10, w * 0.07))
                    .frame(maxHeight: .infinity)
                switch style {
                case .plain: // Printed name only
                    Color.clear
                case .arcs: // Concentric quarter-circles from the bottom-right
                    ZStack {
                        ForEach(Array(([0.75, 0.56, 0.37] as [CGFloat]).enumerated()), id: \.offset) { index, fraction in
                            Circle()
                                .stroke(Theme.Ink.primary.opacity([0.35, 0.50, 0.70][index]),
                                        lineWidth: 1.5)
                                .frame(width: w * fraction * 2, height: w * fraction * 2)
                                .position(x: w, y: h)
                        }
                        Circle()
                            .fill(Theme.Ink.primary.opacity(0.85))
                            .frame(width: w * 0.36, height: w * 0.36)
                            .position(x: w, y: h)
                    }
                case .offsetSquares: // Layered square outlines drifting lower-right
                    ZStack {
                        ForEach(0..<3, id: \.self) { step in
                            Rectangle()
                                .stroke(Theme.Ink.primary.opacity([0.45, 0.30, 0.75][step]),
                                        lineWidth: 1.5)
                                .frame(width: w * 0.52, height: w * 0.52)
                                .position(x: w * (0.46 + 0.09 * CGFloat(step)),
                                          y: h * (0.36 + 0.07 * CGFloat(step)) + w * 0.26)
                        }
                    }
                case .bauhaus: // Filled circle over an arc and baseline rule
                    ZStack {
                        Circle()
                            .fill(Theme.Ink.primary.opacity(0.90))
                            .frame(width: w * 0.52, height: w * 0.52)
                            .position(x: w * 0.69, y: h * 0.54)
                        Path { path in
                            path.addArc(center: CGPoint(x: w * 0.55, y: h * 0.86),
                                        radius: w * 0.36,
                                        startAngle: .degrees(180),
                                        endAngle: .degrees(0),
                                        clockwise: false)
                        }
                        .stroke(Theme.Ink.primary.opacity(0.55), lineWidth: 1.5)
                        Rectangle()
                            .fill(Theme.Ink.primary.opacity(0.55))
                            .frame(width: w * 0.72, height: 1.5)
                            .position(x: w * 0.55, y: h * 0.86)
                        Circle()
                            .stroke(Theme.Ink.primary.opacity(0.70), lineWidth: 1.5)
                            .frame(width: w * 0.07, height: w * 0.07)
                            .position(x: w * 0.29, y: h * 0.39)
                    }
                case .minimalLine: // Ruled lines
                    VStack(alignment: .leading, spacing: h * 0.09) {
                        ForEach(0..<6, id: \.self) { _ in
                            Rectangle()
                                .fill(Theme.Ink.primary.opacity(0.30))
                                .frame(width: w * 0.62, height: 1.5)
                        }
                    }
                    .padding(.leading, w * 0.20)
                    .padding(.top, h * 0.42)
                case .grid:
                    Path { path in
                        let step = w / 6
                        var x = step
                        while x < w {
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: h))
                            x += step
                        }
                        var y = step
                        while y < h {
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: w, y: y))
                            y += step
                        }
                    }
                    .stroke(Theme.Ink.primary.opacity(0.22), lineWidth: 1)
                }
                // Name printed on the front cover.
                if let title {
                    NotebookCoverTitleView(title: title)
                }
            }
        }
    }
}

/// Notebook name printed on the front cover, sized to the cover so
/// it reads the same in the grid and the large editor preview.
/// Never intercepts touches: in the editor it sits over the canvas.
struct NotebookCoverTitleView: View {
    let title: String

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: min(max(w * 0.09, 15), 30), weight: .semibold))
                    .foregroundStyle(Theme.Ink.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Rectangle()
                    .fill(Theme.Ink.primary.opacity(0.55))
                    .frame(width: w * 0.34, height: 1.5)
            }
            .padding(.leading, w * 0.18)
            .padding(.trailing, w * 0.10)
            .padding(.top, h * 0.10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - New Notebook sheet

/// Restyled creation sheet: title, front-cover choice, and default paper.
/// (Paper orientation from the mockups still needs model support.)
private struct NewNotebookSheet: View {
    @Bindable var viewModel: LibraryViewModel
    var onCreated: (Notebook) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String = ""
    @State private var paperType: PaperType = .lined
    @State private var coverStyle: NotebookCoverStyle = .plain
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.large) {
            HStack {
                Text("New Notebook")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(Theme.Ink.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel")
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text("NOTEBOOK TITLE")
                    .font(Theme.Typography.eyebrow)
                    .tracking(2)
                    .foregroundStyle(Theme.Ink.secondary)
                TextField("e.g. Biology 101", text: $title)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .focused($titleFocused)
                    .padding(Theme.Spacing.medium)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Metrics.controlCornerRadius)
                            .stroke(Theme.Ink.hairline, lineWidth: Theme.Metrics.hairlineWidth)
                    )
                    .submitLabel(.done)
                    .onSubmit(create)
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text("COVER")
                    .font(Theme.Typography.eyebrow)
                    .tracking(2)
                    .foregroundStyle(Theme.Ink.secondary)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.medium),
                                   count: 3),
                    spacing: Theme.Spacing.medium
                ) {
                    ForEach(NotebookCoverStyle.allCases) { style in
                        coverOption(style)
                    }
                }
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text("PAPER")
                    .font(Theme.Typography.eyebrow)
                    .tracking(2)
                    .foregroundStyle(Theme.Ink.secondary)
                HStack(spacing: Theme.Spacing.medium) {
                    ForEach(PaperType.allCases) { paper in
                        paperOption(paper)
                    }
                }
            }

            Button(action: create) {
                Label("Create Notebook", systemImage: "pencil.line")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.medium)
                    .background(Theme.Ink.filled, in: RoundedRectangle(cornerRadius: Theme.Metrics.controlCornerRadius))
                    .foregroundStyle(Theme.Ink.onFilled)
            }
            .buttonStyle(.plain)

            Button("Cancel") { dismiss() }
                .frame(maxWidth: .infinity)
                .foregroundStyle(Theme.Ink.primary)

            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.xLarge)
        .frame(minWidth: 560, minHeight: 740)
        .background(Theme.Ink.paper)
        .onAppear { titleFocused = true }
    }

    private func coverOption(_ style: NotebookCoverStyle) -> some View {
        let isSelected = coverStyle == style
        return Button {
            coverStyle = style
        } label: {
            VStack(spacing: Theme.Spacing.small) {
                NotebookCoverArt(style: style)
                    .aspectRatio(Theme.Metrics.coverAspectRatio, contentMode: .fit)
                    .frame(height: 108)
                    .frame(maxWidth: .infinity)
                    .background(Theme.Ink.surface.opacity(0.65))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Metrics.coverCornerRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Metrics.coverCornerRadius)
                            .stroke(isSelected ? Theme.Ink.primary : Theme.Ink.hairline,
                                    lineWidth: isSelected ? 2 : Theme.Metrics.hairlineWidth)
                    )
                    .overlay(alignment: .topTrailing) {
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(Theme.Ink.primary)
                                .background(Theme.Ink.paper, in: Circle())
                                .padding(Theme.Spacing.xSmall)
                        }
                    }
                Text(style.displayName)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(Theme.Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.displayName) cover")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func paperOption(_ paper: PaperType) -> some View {
        let isSelected = paperType == paper
        return Button {
            paperType = paper
        } label: {
            VStack(spacing: Theme.Spacing.small) {
                Image(systemName: paper.systemImageName)
                    .font(.title3)
                Text(paper.displayName)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
            }
            .foregroundStyle(Theme.Ink.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.medium)
            .background(isSelected ? Theme.Ink.primary.opacity(0.10) : Color.clear,
                        in: RoundedRectangle(cornerRadius: Theme.Metrics.controlCornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Metrics.controlCornerRadius)
                    .stroke(isSelected ? Theme.Ink.primary : Theme.Ink.hairline,
                            lineWidth: isSelected ? 1.5 : Theme.Metrics.hairlineWidth)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(paper.displayName) paper")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func create() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let notebook = viewModel.createNotebook(
            title: trimmed.isEmpty ? nil : trimmed,
            defaultPaperType: paperType,
            coverStyle: coverStyle
        )
        onCreated(notebook)
    }
}

