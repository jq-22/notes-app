//
//  OpeningScreenTests.swift
//  NotesTests
//
//  Responsibility: Unit tests for the cold-launch opening screen:
//    1. Presenter state machine — shows on cold launch, never replays
//       on background → foreground cycles, backgrounding mid-animation
//       dismisses it for good
//    2. Timeline schedule — stroke order, ~2.3s drawing duration,
//       monotonic progress, nothing drawn at t=0, complete at the end
//    3. Pen motion — speed varies with curvature (fluid handwriting,
//       not constant-speed reveal) and ink ribbons form correctly
//    4. Logo proportions — signature small and tucked under the
//       right side of the wordmark
//
//  All deterministic: state transitions and timeline sampling are
//  driven directly, with no sleeps or wall-clock dependence.
//

import CoreGraphics
import Foundation
import Testing
@testable import Notes

@Suite("Opening screen — presenter (cold launch only)")
struct OpeningScreenPresenterTests {

    @Test("A fresh presenter (cold launch) presents the opening screen")
    func coldLaunchPresents() {
        let presenter = OpeningScreenPresenter()
        #expect(presenter.isPresented)
        #expect(!presenter.hasFinished)
    }

    @Test("After finishing, background/foreground cycles never replay it")
    func noReplayAfterFinishing() {
        var presenter = OpeningScreenPresenter()
        presenter.animationFinished()
        #expect(!presenter.isPresented)
        #expect(presenter.hasFinished)

        for _ in 0..<3 {
            presenter.scenePhaseChanged(to: .background)
            presenter.scenePhaseChanged(to: .inactive)
            presenter.scenePhaseChanged(to: .active)
            #expect(!presenter.isPresented)
            #expect(presenter.hasFinished)
        }
    }

    @Test("Backgrounding mid-animation dismisses and never replays")
    func backgroundingMidAnimationDismisses() {
        var presenter = OpeningScreenPresenter()
        #expect(presenter.isPresented)

        presenter.scenePhaseChanged(to: .inactive)
        presenter.scenePhaseChanged(to: .background)
        #expect(!presenter.isPresented)
        #expect(presenter.hasFinished)

        // Returning to the app goes straight to the library.
        presenter.scenePhaseChanged(to: .inactive)
        presenter.scenePhaseChanged(to: .active)
        #expect(!presenter.isPresented)
    }

    @Test("Becoming inactive alone (e.g. notification shade) does not dismiss")
    func inactiveDoesNotDismiss() {
        var presenter = OpeningScreenPresenter()
        presenter.scenePhaseChanged(to: .inactive)
        #expect(presenter.isPresented)
        presenter.scenePhaseChanged(to: .active)
        #expect(presenter.isPresented)
        #expect(!presenter.hasFinished)
    }

    @Test("Skipping dismisses permanently")
    func skipDismissesPermanently() {
        var presenter = OpeningScreenPresenter()
        presenter.skip()
        #expect(!presenter.isPresented)
        presenter.scenePhaseChanged(to: .active)
        #expect(!presenter.isPresented)
        #expect(presenter.hasFinished)
    }
}

@Suite("Opening screen — timeline")
struct OpeningTimelineTests {

    @Test("Strokes write in order: underline, b, y, J, Q, Q tick")
    func strokeOrder() {
        let timeline = OpeningTimeline()
        #expect(timeline.strokes.map(\.id) == [.underline, .b, .y, .j, .q, .qTick])
        // Each stroke starts after the previous one ends (pen lift).
        for (previous, next) in zip(timeline.strokes, timeline.strokes.dropFirst()) {
            #expect(next.startTime > previous.endTime)
        }
    }

    @Test("Drawing takes about 2.3 seconds; whole overlay under 2.75")
    func durations() {
        let timeline = OpeningTimeline()
        #expect(timeline.drawingDuration > 2.2)
        #expect(timeline.drawingDuration < 2.4)
        #expect(timeline.presentationDuration > timeline.drawingDuration)
        #expect(timeline.presentationDuration < 2.75)
    }

    @Test("At t=0 and during the initial hold, no ink is drawn")
    func nothingDrawnAtStart() {
        let timeline = OpeningTimeline()
        #expect(timeline.progresses(at: 0).allSatisfy { $0 == 0 })
        #expect(timeline.progresses(at: OpeningTimeline.initialHold)
            .allSatisfy { $0 == 0 })
        #expect(!timeline.isDrawingComplete(at: 0))
    }

    @Test("At the end every stroke is complete")
    func completeAtEnd() {
        let timeline = OpeningTimeline()
        #expect(timeline.progresses(at: timeline.drawingDuration)
            .allSatisfy { $0 == 1 })
        #expect(timeline.progresses(at: timeline.drawingDuration + 10)
            .allSatisfy { $0 == 1 })
        #expect(timeline.isDrawingComplete(at: timeline.drawingDuration))
    }

    @Test("Progress is monotonic and strokes complete strictly in order")
    func monotonicOrderedProgress() {
        let timeline = OpeningTimeline()
        var previous = timeline.progresses(at: 0)
        var elapsed: TimeInterval = 0
        while elapsed <= timeline.drawingDuration {
            elapsed += 0.01
            let current = timeline.progresses(at: elapsed)
            for (before, now) in zip(previous, current) {
                #expect(now >= before)
                #expect(now >= 0 && now <= 1)
            }
            // An earlier stroke is never behind a later one.
            for (earlier, later) in zip(current, current.dropFirst()) {
                #expect(earlier >= later)
            }
            previous = current
        }
    }

    @Test("Only the underline is drawing shortly after the hold")
    func underlineDrawsFirst() {
        let timeline = OpeningTimeline()
        let progresses = timeline.progresses(
            at: OpeningTimeline.initialHold + 0.2
        )
        #expect(progresses[0] > 0 && progresses[0] < 1)
        #expect(progresses.dropFirst().allSatisfy { $0 == 0 })
    }
}

@Suite("Opening screen — pen motion and ink")
struct OpeningPenMotionTests {

    @Test("Pen speed varies with curvature instead of constant speed")
    func speedVariesWithCurvature() {
        let timeline = OpeningTimeline()
        // The J has a tight hook: time per unit length there should
        // be far higher (pen slower) than on its long downstroke.
        let j = timeline.strokes[3].sampled
        let slowest = j.timePerLength.max() ?? 0
        let fastest = j.timePerLength.min() ?? 1
        #expect(slowest / fastest > 2)
    }

    @Test("Pen eases in: early time covers less than its share of arc")
    func penEasesIn() {
        let timeline = OpeningTimeline()
        let underline = timeline.strokes[0].sampled
        #expect(underline.arcFraction(atProgress: 0) == 0)
        #expect(underline.arcFraction(atProgress: 0.25) < 0.24)
        #expect(underline.arcFraction(atProgress: 1) == 1)
    }

    @Test("Arc fraction is monotonic in time progress")
    func arcFractionMonotonic() {
        let timeline = OpeningTimeline()
        for stroke in timeline.strokes {
            var previous = 0.0
            for step in 0...20 {
                let fraction = stroke.sampled.arcFraction(
                    atProgress: Double(step) / 20
                )
                #expect(fraction >= previous)
                previous = fraction
            }
            #expect(previous == 1)
        }
    }

    @Test("Drawn ink: empty at 0, partial with a pen tip mid-stroke, full at 1")
    func drawnInkStates() {
        let timeline = OpeningTimeline()
        let q = timeline.strokes[4].sampled

        let empty = q.drawnInk(atProgress: 0)
        #expect(empty.polygon.isEmpty)
        #expect(empty.tip == nil)

        let partial = q.drawnInk(atProgress: 0.5)
        #expect(partial.polygon.count > 2)
        #expect(partial.tip != nil)
        #expect(partial.tipRadius > 0)

        let full = q.drawnInk(atProgress: 1)
        #expect(full.polygon.count > partial.polygon.count)
        #expect(full.tip == nil)
    }

    @Test("Ink width swells on downstrokes versus upstrokes")
    func widthSwellsOnDownstrokes() {
        let timeline = OpeningTimeline()
        let b = timeline.strokes[1].sampled
        let widths = b.widths
        #expect((widths.max() ?? 0) > (widths.min() ?? 0) * 1.3)
    }
}

@Suite("Opening screen — logo proportions")
struct OpeningLogoProportionTests {

    @Test("Signature is small and tucked under the right of the wordmark")
    func signaturePlacement() {
        let timeline = OpeningTimeline()
        let signatureStrokes = timeline.strokes.dropFirst()
        let bounds = signatureStrokes
            .map(\.sampled.bounds)
            .reduce(CGRect.null) { $0.union($1) }

        // Quite a bit smaller than the wordmark width…
        #expect(bounds.width < OpeningTimeline.designSize.width * 0.45)
        // …sitting under its right side…
        #expect(bounds.minX > OpeningTimeline.designSize.width * 0.5)
        #expect(bounds.maxX <= OpeningTimeline.designSize.width)
        // …and below the underline.
        let underline = timeline.strokes[0].sampled.bounds
        #expect(bounds.minY > underline.maxY)
        #expect(bounds.maxY <= OpeningTimeline.designSize.height)
    }

    @Test("Underline spans most of the wordmark width")
    func underlineSpan() {
        let timeline = OpeningTimeline()
        let underline = timeline.strokes[0].sampled.bounds
        #expect(underline.width > OpeningTimeline.designSize.width * 0.65)
    }
}
