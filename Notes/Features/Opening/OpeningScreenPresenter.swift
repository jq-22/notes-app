//
//  OpeningScreenPresenter.swift
//  Notes
//
//  Responsibility: Cold-launch-only presentation state for the opening
//  screen. One instance lives for the whole process (owned by the app
//  root), starts presented, and once it finishes — naturally, by a tap
//  to skip, or because the app was backgrounded mid-animation — it can
//  never present again. Returning from the background therefore goes
//  straight to the library; only a fresh process (cold launch) shows
//  the animation again. There is deliberately no way to
//  re-present it within the same process.
//

import Foundation

/// Scene phases the presenter cares about, mirrored from SwiftUI's
/// `ScenePhase` so this logic stays testable without a view hierarchy.
enum OpeningScenePhase: Equatable, Sendable {
    case active
    case inactive
    case background
}

struct OpeningScreenPresenter: Equatable, Sendable {

    /// Whether the opening screen overlay is currently on screen.
    /// Starts `true`: a freshly created presenter means a cold launch.
    private(set) var isPresented = true

    /// Whether the opening screen has finished for this process.
    /// Once `true` it never goes back, so the animation cannot replay.
    private(set) var hasFinished = false

    init() {}

    /// The drawing animation and fade-out completed normally.
    mutating func animationFinished() {
        dismiss()
    }

    /// The user tapped to skip the animation.
    mutating func skip() {
        dismiss()
    }

    /// React to the app moving between foreground and background.
    ///
    /// Backgrounding mid-animation dismisses the overlay immediately,
    /// so coming back never replays it or shows a half-drawn state.
    /// Becoming active never (re)presents it.
    mutating func scenePhaseChanged(to phase: OpeningScenePhase) {
        switch phase {
        case .background:
            dismiss()
        case .active, .inactive:
            break
        }
    }

    private mutating func dismiss() {
        isPresented = false
        hasFinished = true
    }
}
