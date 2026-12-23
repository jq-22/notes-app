//
//  OpeningTimeline.swift
//  Notes
//
//  Responsibility: The opening screen's ink — stroke definitions for the
//  underline and the hand-written "by JQ" signature, the schedule that
//  plays them as one continuous pen, and the sampling maths that makes
//  the pen move like a hand: easing into tight curves and loops,
//  speeding down long strokes, lifting only briefly between letters.
//
//  Everything is defined in a fixed "design" coordinate space
//  (560 × 272 points) that the view scales to fit the screen, so the
//  logo proportions match the approved mockup at any size. This file
//  is pure value-type maths (no SwiftUI) so it is unit-testable.
//

import CoreGraphics
import Foundation

struct OpeningTimeline: Sendable {

    // MARK: - Design space

    /// Size of the logo block in design points; the view scales it.
    static let designSize = CGSize(width: 560, height: 272)

    /// Wordmark text frame within the design space.
    static let wordmarkRect = CGRect(x: 0, y: 8, width: 560, height: 124)
    static let wordmarkFontSize: CGFloat = 112
    static let wordmarkTracking: CGFloat = 20

    // MARK: - Timing

    /// Pause with just the wordmark before the pen touches down.
    static let initialHold: TimeInterval = 0.12
    /// Hold on the finished logo before fading out.
    static let holdAfterDrawing: TimeInterval = 0.12
    /// Fade-out duration revealing the library.
    static let fadeDuration: TimeInterval = 0.28
    /// Reduce Motion: finished logo shown for this long, then faded.
    static let reduceMotionHold: TimeInterval = 0.9
    static let reduceMotionFade: TimeInterval = 0.25

    /// The strokes in writing order: underline, then "by JQ".
    enum StrokeID: Int, CaseIterable, Sendable {
        case underline
        case b
        case y
        case j
        case q
        case qTick
    }

    struct Stroke: Sendable {
        let id: StrokeID
        let sampled: SampledStroke
        let duration: TimeInterval
        /// Pen-lift pause after this stroke before the next touchdown.
        let liftAfter: TimeInterval
        /// When this stroke starts, seconds from the animation start.
        let startTime: TimeInterval

        var endTime: TimeInterval { startTime + duration }
    }

    let strokes: [Stroke]

    /// Seconds from animation start until the last stroke is complete
    /// (about 2.3s, matching the approved mockup).
    var drawingDuration: TimeInterval {
        strokes.last?.endTime ?? 0
    }

    /// Drawing + hold + fade: total time the overlay is on screen.
    var presentationDuration: TimeInterval {
        drawingDuration + Self.holdAfterDrawing + Self.fadeDuration
    }

    init() {
        var built: [Stroke] = []
        var clock = Self.initialHold
        for definition in Self.strokeDefinitions {
            built.append(Stroke(
                id: definition.id,
                sampled: SampledStroke(
                    segments: definition.segments,
                    baseWidth: definition.baseWidth
                ),
                duration: definition.duration,
                liftAfter: definition.liftAfter,
                startTime: clock
            ))
            clock += definition.duration + definition.liftAfter
        }
        strokes = built
    }

    // MARK: - Progress

    /// Drawing progress (0...1) of every stroke at `elapsed` seconds.
    /// Monotonic in `elapsed`; strokes complete strictly in order.
    func progresses(at elapsed: TimeInterval) -> [Double] {
        strokes.map { stroke in
            guard elapsed > stroke.startTime else { return 0 }
            guard elapsed < stroke.endTime else { return 1 }
            return (elapsed - stroke.startTime) / stroke.duration
        }
    }

    func isDrawingComplete(at elapsed: TimeInterval) -> Bool {
        elapsed >= drawingDuration
    }

    // MARK: - Stroke definitions

    private struct StrokeDefinition {
        let id: StrokeID
        let segments: [CubicSegment]
        let baseWidth: CGFloat
        let duration: TimeInterval
        let liftAfter: TimeInterval
    }

    /// Signature strokes are authored in a small local box
    /// (195 × 84, baseline y = 52) and placed under the right side of
    /// the wordmark with a slight tilt, per the approved mockup:
    /// quiet small "by", JQ the hero but with restrained flourish —
    /// shallow J loop, short Q tail tick, no underline swoosh.
    private static func signaturePoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let origin = CGPoint(x: 308, y: 158)
        let center = CGPoint(x: 97.5, y: 42)
        let angle = -2.5 * CGFloat.pi / 180
        let dx = x - center.x
        let dy = y - center.y
        return CGPoint(
            x: origin.x + center.x + dx * cos(angle) - dy * sin(angle),
            y: origin.y + center.y + dx * sin(angle) + dy * cos(angle)
        )
    }

    private static func sig(
        _ x0: CGFloat, _ y0: CGFloat,
        _ cx1: CGFloat, _ cy1: CGFloat,
        _ cx2: CGFloat, _ cy2: CGFloat,
        _ x1: CGFloat, _ y1: CGFloat
    ) -> CubicSegment {
        CubicSegment(
            start: signaturePoint(x0, y0),
            control1: signaturePoint(cx1, cy1),
            control2: signaturePoint(cx2, cy2),
            end: signaturePoint(x1, y1)
        )
    }

    private static var strokeDefinitions: [StrokeDefinition] {
        [
            // Hand-drawn underline sweeping under "Notes".
            StrokeDefinition(
                id: .underline,
                segments: [
                    CubicSegment(
                        start: CGPoint(x: 82, y: 144),
                        control1: CGPoint(x: 210, y: 138),
                        control2: CGPoint(x: 360, y: 147),
                        end: CGPoint(x: 478, y: 140)
                    )
                ],
                baseWidth: 3.0,
                duration: 0.40,
                liftAfter: 0.08
            ),
            // "b": ascender loop, stem, then bowl.
            StrokeDefinition(
                id: .b,
                segments: [
                    sig(8, 52, 10, 34, 13, 20, 17, 12),
                    sig(17, 12, 20, 20, 15, 36, 12, 52),
                    sig(12, 52, 18, 40, 30, 36, 31, 44),
                    sig(31, 44, 32, 52, 22, 56, 13, 52)
                ],
                baseWidth: 2.6,
                duration: 0.35,
                liftAfter: 0.05
            ),
            // "y": down, up, then descender loop curling back.
            StrokeDefinition(
                id: .y,
                segments: [
                    sig(35, 33, 38, 42, 41, 48, 44, 52),
                    sig(44, 52, 47, 45, 51, 39, 55, 33),
                    sig(55, 33, 52, 48, 46, 64, 38, 73),
                    sig(38, 73, 33, 78, 30, 72, 36, 66)
                ],
                baseWidth: 2.6,
                duration: 0.30,
                liftAfter: 0.09
            ),
            // "J": entry curve, long downstroke, shallow hook below
            // the baseline.
            StrokeDefinition(
                id: .j,
                segments: [
                    sig(68, 24, 78, 12, 90, 10, 92, 18),
                    sig(92, 18, 92, 34, 90, 48, 84, 60),
                    sig(84, 60, 78, 72, 64, 74, 61, 64)
                ],
                baseWidth: 3.4,
                duration: 0.34,
                liftAfter: 0.07
            ),
            // "Q": elegant egg-shaped oval.
            StrokeDefinition(
                id: .q,
                segments: [
                    sig(136, 9, 152, 8, 164, 20, 165, 34),
                    sig(165, 34, 166, 48, 154, 57, 140, 57),
                    sig(140, 57, 124, 57, 113, 47, 114, 32),
                    sig(114, 32, 115, 18, 124, 10, 136, 9)
                ],
                baseWidth: 3.4,
                duration: 0.33,
                liftAfter: 0.05
            ),
            // Q tail: short tick crossing the oval's lower right.
            StrokeDefinition(
                id: .qTick,
                segments: [
                    sig(148, 48, 156, 54, 164, 60, 174, 62)
                ],
                baseWidth: 2.6,
                duration: 0.11,
                liftAfter: 0
            )
        ]
    }
}

// MARK: - Cubic segments

struct CubicSegment: Sendable {
    let start: CGPoint
    let control1: CGPoint
    let control2: CGPoint
    let end: CGPoint

    func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t
        let a = u * u * u
        let b = 3 * u * u * t
        let c = 3 * u * t * t
        let d = t * t * t
        return CGPoint(
            x: a * start.x + b * control1.x + c * control2.x + d * end.x,
            y: a * start.y + b * control1.y + c * control2.y + d * end.y
        )
    }
}

// MARK: - Sampled stroke with hand-like velocity

/// A stroke pre-sampled by arc length, with a time mapping that slows
/// the pen in tight curves and at touchdown/lift-off, and speeds it
/// down long strokes — the variation that makes ink read as written
/// rather than mechanically revealed. Width swells on downstrokes and
/// tapers at the ends, like a fountain pen.
struct SampledStroke: Sendable {

    /// Centreline points, evenly spaced in the curve parameter.
    let points: [CGPoint]
    /// Ink width at each point.
    let widths: [CGFloat]
    /// Cumulative fraction of stroke time spent by each point (0...1).
    let timeFractions: [Double]
    /// Cumulative fraction of arc length at each point (0...1).
    let arcFractions: [Double]
    /// Time per unit length for each interval; varies with curvature.
    let timePerLength: [Double]
    let totalLength: CGFloat
    /// Bounding box of the centreline.
    let bounds: CGRect

    init(segments: [CubicSegment], baseWidth: CGFloat, samplesPerSegment: Int = 48) {
        var pts: [CGPoint] = []
        for segment in segments {
            let firstStep = pts.isEmpty ? 0 : 1
            for step in firstStep...samplesPerSegment {
                pts.append(segment.point(at: CGFloat(step) / CGFloat(samplesPerSegment)))
            }
        }
        points = pts

        // Interval lengths and directions.
        var lengths: [CGFloat] = []
        var directions: [CGPoint] = []
        for index in 1..<pts.count {
            let dx = pts[index].x - pts[index - 1].x
            let dy = pts[index].y - pts[index - 1].y
            let length = max(hypot(dx, dy), 0.0001)
            lengths.append(length)
            directions.append(CGPoint(x: dx / length, y: dy / length))
        }
        let total = lengths.reduce(0, +)
        totalLength = total

        var arc: [Double] = [0]
        var running: CGFloat = 0
        for length in lengths {
            running += length
            arc.append(Double(running / total))
        }
        arcFractions = arc

        // Curvature at each point: direction change per unit length.
        func curvature(at index: Int) -> CGFloat {
            guard index > 0, index < directions.count else { return 0 }
            let before = directions[index - 1]
            let after = directions[index]
            let dot = min(max(before.x * after.x + before.y * after.y, -1), 1)
            let angle = acos(dot)
            let span = (lengths[index - 1] + lengths[index]) / 2
            return angle / max(span, 0.0001)
        }

        // Time per interval: slower where curvature is high (tight
        // loops), slower at touchdown and lift-off, faster elsewhere.
        var perLength: [Double] = []
        var intervalTimes: [Double] = []
        for index in lengths.indices {
            // Cap curvature so the sharp joins between letterform
            // segments slow the pen without making it stop dead —
            // a hand rounds those corners, it doesn't pause on them.
            let kappa = min((curvature(at: index) + curvature(at: index + 1)) / 2, 0.12)
            let curveSpeed = 1 / (1 + 16 * Double(kappa))
            let midArc = (arc[index] + arc[index + 1]) / 2
            let endSpeed = 0.6 + 0.4 * sin(Double.pi * midArc)
            let dt = Double(lengths[index]) / (curveSpeed * endSpeed)
            intervalTimes.append(dt)
            perLength.append(dt / Double(lengths[index]))
        }
        timePerLength = perLength

        let totalTime = intervalTimes.reduce(0, +)
        var times: [Double] = [0]
        var elapsed: Double = 0
        for dt in intervalTimes {
            elapsed += dt
            times.append(elapsed / totalTime)
        }
        timeFractions = times

        // Width: swell on downstrokes, hairline on upstrokes, taper
        // at both ends of the stroke.
        widths = pts.indices.map { index in
            let direction: CGPoint
            if index == 0 {
                direction = directions[0]
            } else if index >= directions.count {
                direction = directions[directions.count - 1]
            } else {
                let a = directions[index - 1]
                let b = directions[index]
                let length = max(hypot(a.x + b.x, a.y + b.y), 0.0001)
                direction = CGPoint(x: (a.x + b.x) / length, y: (a.y + b.y) / length)
            }
            let downstroke = max(0, direction.y)
            let fraction = arc[index]
            let taper = 0.45 + 0.55
                * Self.smoothstep(0, 0.07, fraction)
                * Self.smoothstep(0, 0.07, 1 - fraction)
            return baseWidth * (0.74 + 0.48 * downstroke) * CGFloat(taper)
        }

        bounds = pts.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    private static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Arc-length fraction the pen has reached at time `progress`.
    /// Deliberately not equal to `progress`: the pen's speed varies.
    func arcFraction(atProgress progress: Double) -> Double {
        let clamped = min(max(progress, 0), 1)
        guard clamped > 0 else { return 0 }
        guard clamped < 1 else { return 1 }
        let index = intervalIndex(forProgress: clamped)
        let span = timeFractions[index + 1] - timeFractions[index]
        let local = span > 0 ? (clamped - timeFractions[index]) / span : 0
        return arcFractions[index] + local * (arcFractions[index + 1] - arcFractions[index])
    }

    private func intervalIndex(forProgress progress: Double) -> Int {
        var low = 0
        var high = timeFractions.count - 2
        while low < high {
            let mid = (low + high + 1) / 2
            if timeFractions[mid] <= progress {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }

    /// The ink drawn so far at time `progress`, as a filled ribbon
    /// polygon plus the pen tip position/radius for the wet nib.
    func drawnInk(atProgress progress: Double) -> DrawnInk {
        let clamped = min(max(progress, 0), 1)
        guard clamped > 0 else { return DrawnInk(polygon: [], tip: nil, tipRadius: 0) }

        var centreline: [CGPoint]
        var inkWidths: [CGFloat]
        if clamped >= 1 {
            centreline = points
            inkWidths = widths
        } else {
            let index = intervalIndex(forProgress: clamped)
            let span = timeFractions[index + 1] - timeFractions[index]
            let local = span > 0 ? (clamped - timeFractions[index]) / span : 0
            let tip = CGPoint(
                x: points[index].x + CGFloat(local) * (points[index + 1].x - points[index].x),
                y: points[index].y + CGFloat(local) * (points[index + 1].y - points[index].y)
            )
            let tipWidth = widths[index]
                + CGFloat(local) * (widths[index + 1] - widths[index])
            centreline = Array(points[...index]) + [tip]
            inkWidths = Array(widths[...index]) + [tipWidth]
        }

        // Offset the centreline along its normals to form a ribbon.
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for index in centreline.indices {
            let previous = centreline[max(index - 1, 0)]
            let next = centreline[min(index + 1, centreline.count - 1)]
            var dx = next.x - previous.x
            var dy = next.y - previous.y
            let length = max(hypot(dx, dy), 0.0001)
            dx /= length
            dy /= length
            let half = inkWidths[index] / 2
            let point = centreline[index]
            left.append(CGPoint(x: point.x - dy * half, y: point.y + dx * half))
            right.append(CGPoint(x: point.x + dy * half, y: point.y - dx * half))
        }

        let tipRadius = (inkWidths.last ?? 0) * 0.55
        return DrawnInk(
            polygon: left + right.reversed(),
            tip: clamped < 1 ? centreline.last : nil,
            tipRadius: tipRadius
        )
    }

    struct DrawnInk: Sendable {
        let polygon: [CGPoint]
        /// Pen head position while the stroke is being written.
        let tip: CGPoint?
        let tipRadius: CGFloat
    }
}
