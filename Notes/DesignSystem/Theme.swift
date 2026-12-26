//
//  Theme.swift
//  Notes
//
//  Responsibility: Single source of truth for colours, spacing, fonts, corner radii, and shadows across the app.
//  Follows system light/dark mode and 8pt spatial grid tokens.
//  Dependencies: SwiftUI.
//

import SwiftUI

public enum Theme {
    // MARK: - 8pt Spatial Grid Spacing
    public enum Spacing {
        /// 4pt: Sub-grid half-step for micro-spacings (hairlines, badges, compact dividers)
        public static let xSmall: CGFloat = 4
        /// 8pt: Base 1x grid token
        public static let small: CGFloat = 8
        /// 16pt: Standard 2x grid token (standardized from 12pt)
        public static let medium: CGFloat = 16
        /// 24pt: Standard 3x grid token (standardized from 20pt)
        public static let large: CGFloat = 24
        /// 32pt: Standard 4x grid token
        public static let xLarge: CGFloat = 32

        // Explicit grid multiples
        public static let grid8: CGFloat = 8
        public static let grid16: CGFloat = 16
        public static let grid24: CGFloat = 24
        public static let grid32: CGFloat = 32
    }

    // MARK: - Standardized Corner Radii
    public enum CornerRadius {
        /// 16pt: Page thumbnails in sidebar
        public static let pageThumbnail: CGFloat = 16
        /// 16pt: Alias for pageThumbnail
        public static let thumbnail: CGFloat = 16
        /// 12pt: Notion-style page link cards
        public static let linkCard: CGFloat = 12
        /// 8pt: Table column/row divider handles
        public static let tableHandle: CGFloat = 8
        /// 8pt: Floating action pills and toolbars
        public static let floatingPill: CGFloat = 8

        // Semantic & Legacy aliases
        public static let small: CGFloat = 8
        public static let medium: CGFloat = 12
        public static let page: CGFloat = 4
    }

    // MARK: - Sidebar Thumbnail Metrics
    public enum Thumbnail {
        public static let width: CGFloat = 44
        public static let height: CGFloat = 62
        public static let lineSpacing: CGFloat = 8
    }

    // MARK: - Light / Dark Dynamic Colors
    public enum Colors {
        public static let canvasWorkspaceBackground = Color(uiColor: .secondarySystemBackground)
        public static let pageBackground = Color(uiColor: .systemBackground)
        public static let pageBorder = Color(uiColor: .separator)
        public static let paperRuleLine = Color(
            uiColor: UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor(white: 1.0, alpha: 0.22)
                    : UIColor(white: 0.0, alpha: 0.14)
            }
        )
        /// Monochrome faint margin line (mockup: no red).
        public static let paperMarginLine = Color(
            uiColor: UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor(white: 1.0, alpha: 0.28)
                    : UIColor(white: 0.0, alpha: 0.20)
            }
        )
        public static let selectedThumbnailBorder = Color.accentColor

        // R2 & R3 Dynamic Tokens
        public static let cardBorder = Color.primary.opacity(0.12)
        public static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
        public static let floatingChromeBackground = Color(uiColor: .systemBackground)
        public static let floatingChromeBorder = Color(uiColor: .separator)
        public static let handleFill = Color(uiColor: .systemBackground)
        public static let handleBorder = Color.accentColor
        public static let handleIcon = Color.accentColor
    }

    // MARK: - Monochrome Redesign Tokens (Stage 1)
    /// Strict black-and-white identity: ink on paper in light mode, paper-white on
    /// black in dark mode. No coloured accent in redesigned surfaces.
    public enum Ink {
        /// Primary foreground / ink.
        public static let primary = Color.primary
        /// Page / app background.
        public static let paper = Color(uiColor: .systemBackground)
        /// Slightly raised surface (sidebar, sheet, popover).
        public static let surface = Color(uiColor: .secondarySystemBackground)
        /// Hairline rules and cover outlines.
        public static let hairline = Color.primary.opacity(0.16)
        /// Secondary text.
        public static let secondary = Color.secondary
        /// Filled primary button background (inverts with appearance).
        public static let filled = Color.primary
        /// Text on a filled primary button.
        public static let onFilled = Color(uiColor: .systemBackground)
        /// Dashed "new" tile / empty-state outline.
        public static let dashedOutline = Color.primary.opacity(0.35)
    }

    public enum Metrics {
        public static let hairlineWidth: CGFloat = 1
        public static let sidebarWidth: CGFloat = 248
        public static let coverCornerRadius: CGFloat = 6
        public static let sheetCornerRadius: CGFloat = 16
        public static let controlCornerRadius: CGFloat = 10
        public static let coverAspectRatio: CGFloat = 0.72 // width / height, notebook-like
        public static let gridMinimumCoverWidth: CGFloat = 168
    }

    public enum Typography {
        public static let wordmark = Font.system(.title3, design: .default).weight(.semibold)
        public static let eyebrow = Font.caption.weight(.semibold)
        public static let screenTitle = Font.largeTitle.weight(.semibold)
        public static let coverTitle = Font.subheadline.weight(.semibold)
        public static let coverMeta = Font.caption
        public static let sidebarRow = Font.body
    }

    // MARK: - Elevation & Shadow Tokens
    public enum Shadows {
        public struct ShadowToken: Equatable, Sendable {
            public let color: Color
            public let radius: CGFloat
            public let x: CGFloat
            public let y: CGFloat

            public init(color: Color, radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) {
                self.color = color
                self.radius = radius
                self.x = x
                self.y = y
            }
        }

        /// Subtle card / badge shadow (link cards, page thumbnails)
        public static let subtleCard = ShadowToken(
            color: Color.black.opacity(0.08),
            radius: 3,
            x: 0,
            y: 1
        )

        /// Floating toolbar / pill shadow
        public static let floating = ShadowToken(
            color: Color.black.opacity(0.16),
            radius: 8,
            x: 0,
            y: 3
        )

        /// Precision handle shadow (table drag handles, resize handles)
        public static let handle = ShadowToken(
            color: Color.black.opacity(0.20),
            radius: 2,
            x: 0,
            y: 1
        )
    }

    // MARK: - Typography Tokens
    public enum Fonts {
        public static let pageHeader = Font.headline
        public static let rowTitle = Font.body
        public static let rowSubtitle = Font.caption
        public static let badge = Font.caption2.weight(.medium)
        public static let cardTitle = Font.subheadline.weight(.semibold)
        public static let cardBreadcrumb = Font.caption2
    }
}

// MARK: - View Extension for Theme Shadows
public extension View {
    func themeShadow(_ token: Theme.Shadows.ShadowToken) -> some View {
        self.shadow(color: token.color, radius: token.radius, x: token.x, y: token.y)
    }
}

// MARK: - Monochrome Toggle

/// Switch that stays readable under the app's monochrome `.tint(.primary)`:
/// the system switch paints track and thumb both white in dark mode, so the
/// on state was invisible. Here on = filled ink track with a paper thumb
/// (white track/black thumb in dark, black track/white thumb in light);
/// off = muted track with a hairline-outlined paper thumb.
public struct MonochromeToggleStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    configuration.isOn.toggle()
                }
            } label: {
                Capsule()
                    .fill(configuration.isOn ? Theme.Ink.filled : Theme.Ink.primary.opacity(0.15))
                    .frame(width: 51, height: 31)
                    .overlay(
                        Capsule()
                            .stroke(Theme.Ink.primary.opacity(configuration.isOn ? 0 : 0.35),
                                    lineWidth: Theme.Metrics.hairlineWidth)
                    )
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(Theme.Ink.paper)
                            .overlay(
                                Circle()
                                    .stroke(Theme.Ink.primary.opacity(0.35),
                                            lineWidth: Theme.Metrics.hairlineWidth)
                            )
                            .frame(width: 27, height: 27)
                            .padding(2)
                    }
            }
            .buttonStyle(.plain)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) {
                configuration.label
            }
        }
    }
}

public extension ToggleStyle where Self == MonochromeToggleStyle {
    static var monochrome: MonochromeToggleStyle { MonochromeToggleStyle() }
}

// MARK: - Appearance Preference

/// System / Light / Dark, chosen in Settings (Stage 2). Strict
/// black-and-white either way; light is the exact inverse of dark.
public enum AppearancePreference: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public static let defaultsKey = "Notes.appearancePreference"
}
