//
//  OpeningScreenView.swift
//  Notes
//
//  Responsibility: The cold-launch opening screen. The "Notes"
//  wordmark is present from the first frame; a hand-drawn underline
//  sweeps beneath it, then "by JQ" is signed in calligraphic ink by
//  one continuous pen (see OpeningTimeline), holds briefly, and fades
//  out to reveal the library. Black on white in light mode, white on
//  black in dark mode. Tap to skip. Reduce Motion shows the finished
//  logo briefly with no drawing animation.
//
//  Presentation lifetime (cold launch only, never on return from
//  background) is owned by OpeningScreenPresenter in the app root;
//  this view only plays the animation and reports when it is done.
//

import SwiftUI

struct OpeningScreenView: View {
    /// Called once the fade-out has finished (or a skip fade has).
    let onFinished: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let timeline = OpeningTimeline()

    @State private var startDate: Date?
    @State private var opacity: Double = 1
    @State private var isFinishing = false

    private var ink: Color { colorScheme == .dark ? .white : .black }
    private var background: Color { colorScheme == .dark ? .black : .white }

    var body: some View {
        GeometryReader { geometry in
            let scale = min(
                geometry.size.width / 640,
                geometry.size.height / 420,
                1.25
            )
            ZStack {
                background
                logo
                    .frame(
                        width: OpeningTimeline.designSize.width,
                        height: OpeningTimeline.designSize.height
                    )
                    .scaleEffect(max(scale, 0.4))
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .opacity(opacity)
        .contentShape(Rectangle())
        .onTapGesture { skip() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Notes by JQ")
        .accessibilityHint("Opening screen. Activate to continue.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { skip() }
        .onAppear {
            if startDate == nil {
                startDate = Date()
            }
        }
        .task {
            await playToCompletion()
        }
    }

    // MARK: - Logo

    private var logo: some View {
        ZStack(alignment: .topLeading) {
            // Wordmark: static from the first frame. The trailing
            // tracking offset is compensated so it stays centred.
            Text("Notes")
                .font(.system(
                    size: OpeningTimeline.wordmarkFontSize,
                    weight: .medium
                ))
                .tracking(OpeningTimeline.wordmarkTracking)
                .foregroundStyle(ink)
                .frame(
                    width: OpeningTimeline.wordmarkRect.width,
                    height: OpeningTimeline.wordmarkRect.height
                )
                .offset(
                    x: OpeningTimeline.wordmarkRect.minX
                        + OpeningTimeline.wordmarkTracking / 2,
                    y: OpeningTimeline.wordmarkRect.minY
                )

            // Ink: underline, then the signature, drawn by one pen.
            if reduceMotion {
                inkCanvas(elapsed: timeline.drawingDuration)
            } else {
                TimelineView(.animation) { context in
                    inkCanvas(elapsed: elapsed(at: context.date))
                }
            }
        }
    }

    private func elapsed(at date: Date) -> TimeInterval {
        guard let startDate else { return 0 }
        return max(date.timeIntervalSince(startDate), 0)
    }

    private func inkCanvas(elapsed: TimeInterval) -> some View {
        let progresses = timeline.progresses(at: elapsed)
        return Canvas { context, _ in
            for (stroke, progress) in zip(timeline.strokes, progresses)
            where progress > 0 {
                let drawn = stroke.sampled.drawnInk(atProgress: progress)
                guard drawn.polygon.count > 2 else { continue }
                var path = Path()
                path.move(to: drawn.polygon[0])
                for point in drawn.polygon.dropFirst() {
                    path.addLine(to: point)
                }
                path.closeSubpath()
                context.fill(path, with: .color(ink))

                // Wet nib at the pen head while writing.
                if let tip = drawn.tip, drawn.tipRadius > 0 {
                    let nib = Path(ellipseIn: CGRect(
                        x: tip.x - drawn.tipRadius,
                        y: tip.y - drawn.tipRadius,
                        width: drawn.tipRadius * 2,
                        height: drawn.tipRadius * 2
                    ))
                    context.fill(nib, with: .color(ink))
                }
            }
        }
        .frame(
            width: OpeningTimeline.designSize.width,
            height: OpeningTimeline.designSize.height
        )
        .accessibilityHidden(true)
    }

    // MARK: - Playback

    private func playToCompletion() async {
        if reduceMotion {
            try? await Task.sleep(for: .seconds(OpeningTimeline.reduceMotionHold))
            guard !Task.isCancelled, !isFinishing else { return }
            await fadeOut(duration: OpeningTimeline.reduceMotionFade)
            return
        }
        let wait = timeline.drawingDuration + OpeningTimeline.holdAfterDrawing
        try? await Task.sleep(for: .seconds(wait))
        guard !Task.isCancelled, !isFinishing else { return }
        await fadeOut(duration: OpeningTimeline.fadeDuration)
    }

    private func skip() {
        guard !isFinishing else { return }
        Task { await fadeOut(duration: 0.2) }
    }

    private func fadeOut(duration: TimeInterval) async {
        guard !isFinishing else { return }
        isFinishing = true
        withAnimation(.easeOut(duration: duration)) {
            opacity = 0
        }
        try? await Task.sleep(for: .seconds(duration))
        // If the app was backgrounded mid-fade the presenter has
        // already dismissed this view; finishing again is a no-op
        // for the presenter, but avoid calling back after cancel.
        guard !Task.isCancelled else { return }
        onFinished()
    }
}
