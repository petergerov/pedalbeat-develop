import Foundation

/// Studio finish for the Session kits: per-voice EQ, a little weight, and a short room.
/// Existing kits leave `KitRecipe.finish` empty, so a rebuild of those stays unchanged.
enum KitFinish: String {
    case standard, rock, brushes, world, worldPlus

    static func apply(_ L: inout [Float], _ R: inout [Float], rate: Double, drum: Drum, style: KitFinish) {
        let v = voice(drum, style: style)
        if v.hp > 20 { highpass(&L, rate: rate, freq: v.hp); highpass(&R, rate: rate, freq: v.hp) }
        for eq in v.eqs {
            peak(&L, rate: rate, freq: eq.f, gainDB: eq.db, q: eq.q)
            peak(&R, rate: rate, freq: eq.f, gainDB: eq.db, q: eq.q)
        }
        if v.lp > 20 {
            for _ in 0..<max(1, v.lpPasses) {
                lowpass(&L, rate: rate, freq: v.lp)
                lowpass(&R, rate: rate, freq: v.lp)
            }
        }
        if v.sat > 0 { saturate(&L, amount: v.sat); saturate(&R, amount: v.sat) }
        if v.punch > 0 { punch(&L, rate: rate, amount: v.punch); punch(&R, rate: rate, amount: v.punch) }
        if v.weight > 0 {
            weight(&L, rate: rate, low: v.weightLow, high: v.weightHigh, hold: v.weightHold, decay: v.weightDecay, amount: v.weight)
            weight(&R, rate: rate, low: v.weightLow, high: v.weightHigh, hold: v.weightHold, decay: v.weightDecay, amount: v.weight)
        }
        if v.align { alignOnset(&L, &R, rate: rate) }
        if v.damp > 0 { damp(&L, rate: rate, start: v.dampStart, time: v.dampTime, end: v.damp); damp(&R, rate: rate, start: v.dampStart, time: v.dampTime, end: v.damp) }
        if v.room > 0 { room(&L, &R, rate: rate, mix: v.room, bright: v.roomBright) }
        // Keep a little headroom so later kit normalisation still has a true peak to measure.
        var peak: Float = 0
        for i in L.indices { peak = max(peak, abs(L[i]), abs(R[i])) }
        if peak > 0.98 {
            let g = 0.98 / peak
            for i in L.indices { L[i] *= g; R[i] *= g }
        }
    }

    private struct EQ { var f: Double; var db: Double; var q: Double }
    private struct Voice {
        var hp: Double = 20
        var lp: Double = 0
        var lpPasses: Int = 1
        var eqs: [EQ] = []
        var sat: Float = 0
        var punch: Float = 0
        var room: Float = 0
        var roomBright: Bool = false
        /// Hold a short band so the shell stays under the stick, the way a produced kit does.
        var weight: Float = 0
        var weightLow: Double = 30
        var weightHigh: Double = 90
        var weightHold: Double = 0.05
        var weightDecay: Double = 0.09
        /// Drop a slow pre-hit so the chick lands with the other drums.
        var align: Bool = false
        /// Let the tom speak, then settle, so the shell does not hang past the hit.
        var damp: Float = 0
        var dampStart: Double = 0.08
        var dampTime: Double = 0.28
    }

    private static func voice(_ drum: Drum, style: KitFinish) -> Voice {
        switch (style, drum) {
        case (.standard, .kick):
            return Voice(hp: 28, eqs: [EQ(f: 54, db: 2.4, q: 0.7), EQ(f: 140, db: -3.2, q: 0.85), EQ(f: 2800, db: -1.8, q: 0.9)],
                         sat: 0.14, punch: 0, room: 0.04,
                         weight: 0.82, weightLow: 28, weightHigh: 88, weightHold: 0.055, weightDecay: 0.09)
        case (.worldPlus, .kick):
            return Voice(hp: 28, eqs: [EQ(f: 48, db: -1.8, q: 0.75), EQ(f: 86, db: 2.8, q: 0.8), EQ(f: 150, db: -1.2, q: 0.85)],
                         sat: 0.06, punch: 0.02, room: 0.04,
                         weight: 0.7, weightLow: 42, weightHigh: 115, weightHold: 0.12, weightDecay: 0.18)
        case (.rock, .kick):
            return Voice(hp: 30, eqs: [EQ(f: 52, db: 5.2, q: 0.65), EQ(f: 125, db: -5.0, q: 0.8), EQ(f: 3400, db: 2.4, q: 1.05)],
                         sat: 0.18, punch: 0.16, room: 0.035)
        case (.brushes, .kick):
            return Voice(hp: 28, eqs: [EQ(f: 52, db: 2.8, q: 0.7), EQ(f: 150, db: -2.2, q: 0.9), EQ(f: 2800, db: -3.2, q: 0.9)],
                         sat: 0.04, punch: 0, room: 0.05,
                         weight: 0.9, weightLow: 28, weightHigh: 92, weightHold: 0.18, weightDecay: 0.36)
        case (.world, .kick):
            return Voice(hp: 30, eqs: [EQ(f: 46, db: -2.4, q: 0.75), EQ(f: 92, db: 3.4, q: 0.8), EQ(f: 160, db: -0.8, q: 0.85)],
                         sat: 0.05, punch: 0.02, room: 0.04,
                         weight: 0.38, weightLow: 42, weightHigh: 108, weightHold: 0.07, weightDecay: 0.12)
        case (.standard, .snare):
            return Voice(hp: 72, eqs: [EQ(f: 175, db: 1.2, q: 0.85), EQ(f: 340, db: 1.2, q: 0.9), EQ(f: 900, db: -1.0, q: 1.0), EQ(f: 3600, db: 0.6, q: 0.9), EQ(f: 9500, db: -2.4, q: 0.7)],
                         sat: 0.1, punch: 0.08, room: 0.07,
                         weight: 0.72, weightLow: 125, weightHigh: 230, weightHold: 0.048, weightDecay: 0.08)
        case (.worldPlus, .snare):
            return Voice(hp: 130, eqs: [EQ(f: 200, db: -6.0, q: 0.78), EQ(f: 380, db: -8.5, q: 0.78), EQ(f: 900, db: -2.4, q: 0.8),
                                       EQ(f: 1500, db: -1.6, q: 0.8), EQ(f: 4200, db: -1.6, q: 0.8), EQ(f: 9500, db: 8.2, q: 0.55), EQ(f: 11500, db: 2.0, q: 0.6)],
                         sat: 0.04, punch: 0.06, room: 0.06, damp: 0.22, dampStart: 0.1, dampTime: 0.22)
        case (.rock, .snare):
            return Voice(hp: 70, eqs: [EQ(f: 210, db: 1.6, q: 0.8), EQ(f: 310, db: 3.4, q: 0.85), EQ(f: 700, db: -1.2, q: 1.0), EQ(f: 4200, db: -1.4, q: 0.9)],
                         sat: 0.12, punch: 0.26, room: 0.04)
        case (.brushes, .snare):
            return Voice(hp: 230, lp: 12500,
                         eqs: [EQ(f: 200, db: -4.5, q: 0.8), EQ(f: 360, db: -7.2, q: 0.85), EQ(f: 900, db: 1.0, q: 0.8),
                               EQ(f: 3200, db: 3.0, q: 0.7), EQ(f: 5200, db: 1.4, q: 0.75), EQ(f: 9000, db: 1.1, q: 0.7)],
                         sat: 0.02, punch: 0, room: 0.05)
        case (.world, .snare):
            return Voice(hp: 130, eqs: [EQ(f: 200, db: -6.0, q: 0.78), EQ(f: 380, db: -8.5, q: 0.78), EQ(f: 900, db: -2.4, q: 0.8),
                                       EQ(f: 1500, db: -1.6, q: 0.8), EQ(f: 4200, db: -1.6, q: 0.8), EQ(f: 9500, db: 8.2, q: 0.55), EQ(f: 11500, db: 2.0, q: 0.6)],
                         sat: 0.04, punch: 0.06, room: 0.06, damp: 0.22, dampStart: 0.1, dampTime: 0.22)
        case (.standard, .hatPedal):
            return Voice(hp: 70, eqs: [EQ(f: 280, db: 0.8, q: 0.8), EQ(f: 7000, db: -1.4, q: 0.7)],
                         room: 0.025, roomBright: true, align: true)
        case (.standard, .hatClosed):
            return Voice(hp: 280, eqs: [EQ(f: 5500, db: 0.6, q: 0.7), EQ(f: 10000, db: -1.2, q: 0.7)],
                         room: 0.035, roomBright: true)
        case (.standard, .hatOpen):
            return Voice(hp: 260, eqs: [EQ(f: 1400, db: -1.4, q: 0.8), EQ(f: 5200, db: 1.2, q: 0.8), EQ(f: 10000, db: -3.2, q: 0.7)],
                         room: 0.03, roomBright: true)
        case (.rock, .hatPedal):
            return Voice(hp: 90, eqs: [EQ(f: 280, db: 2.4, q: 0.8), EQ(f: 3500, db: -1.5, q: 0.8), EQ(f: 9000, db: -2.0, q: 0.7)],
                         room: 0.02, roomBright: true)
        case (.rock, .hatClosed), (.rock, .hatOpen):
            return Voice(hp: 320, eqs: [EQ(f: 7000, db: 1.2, q: 0.7), EQ(f: 11000, db: 0.4, q: 0.7)],
                         room: 0.02, roomBright: true)
        case (.brushes, .hatPedal):
            return Voice(hp: 240, lp: 7600, lpPasses: 2,
                         eqs: [EQ(f: 1600, db: 1.4, q: 0.8), EQ(f: 3800, db: 1.6, q: 0.75), EQ(f: 7800, db: -3.6, q: 0.65)],
                         room: 0.03, roomBright: false, align: true)
        case (.brushes, .hatClosed):
            return Voice(hp: 260, lp: 7400, lpPasses: 2,
                         eqs: [EQ(f: 1700, db: 1.5, q: 0.8), EQ(f: 4000, db: 1.8, q: 0.75), EQ(f: 8000, db: -4.2, q: 0.65)],
                         room: 0.035, roomBright: false)
        case (.brushes, .hatOpen):
            return Voice(hp: 220,
                         eqs: [EQ(f: 620, db: -2.4, q: 0.9), EQ(f: 2800, db: 1.2, q: 0.8), EQ(f: 7000, db: 0.6, q: 0.7), EQ(f: 11000, db: -2.0, q: 0.7)],
                         room: 0.04, roomBright: false)
        case (.world, .hatClosed):
            return Voice(hp: 380, eqs: [EQ(f: 2800, db: 0.6, q: 0.8), EQ(f: 5200, db: 0.8, q: 0.75), EQ(f: 10500, db: -0.8, q: 0.7)],
                         room: 0.025, roomBright: true, align: true)
        case (.world, .hatPedal), (.world, .hatOpen), (.world, .shaker):
            return Voice(hp: 420, lp: 7600, lpPasses: 2,
                         eqs: [EQ(f: 1800, db: 0.8, q: 0.8), EQ(f: 3400, db: 1.4, q: 0.75), EQ(f: 6200, db: -2.2, q: 0.7)],
                         room: 0.04, roomBright: false, align: true)
        case (.worldPlus, .hatClosed), (.worldPlus, .hatPedal):
            return Voice(hp: 260, eqs: [EQ(f: 3200, db: 2.2, q: 0.75), EQ(f: 5200, db: 1.4, q: 0.75), EQ(f: 9000, db: -3.0, q: 0.65), EQ(f: 12000, db: -4.2, q: 0.6)],
                         room: 0.03, roomBright: false)
        case (.worldPlus, .hatOpen):
            return Voice(hp: 280, lp: 8200, lpPasses: 1,
                         eqs: [EQ(f: 1400, db: -3.0, q: 0.8), EQ(f: 4000, db: 5.0, q: 0.65), EQ(f: 5400, db: 3.6, q: 0.65), EQ(f: 8800, db: -3.2, q: 0.65)],
                         room: 0.03, roomBright: false)
        case (_, .hatClosed), (_, .hatPedal), (_, .hatOpen):
            let air: Double = style == .rock ? 2.0 : 1.2
            return Voice(hp: 280, eqs: [EQ(f: 6500, db: air, q: 0.7), EQ(f: 10000, db: 1.0, q: 0.7)],
                         room: style == .brushes ? 0.08 : 0.05, roomBright: true)
        case (.standard, .ride):
            return Voice(hp: 150, eqs: [EQ(f: 320, db: 3.6, q: 0.7), EQ(f: 1100, db: -2.4, q: 0.8), EQ(f: 9000, db: -1.6, q: 0.7)],
                         room: 0.06, roomBright: true)
        case (.standard, .rideBell):
            return Voice(hp: 180, eqs: [EQ(f: 380, db: 3.2, q: 0.75), EQ(f: 3200, db: 0.6, q: 0.8), EQ(f: 10000, db: -7.0, q: 0.65)],
                         room: 0.05, roomBright: true)
        case (.standard, .crash):
            return Voice(hp: 170, eqs: [EQ(f: 500, db: -0.6, q: 0.8), EQ(f: 7000, db: 1.0, q: 0.7)],
                         room: 0.08, roomBright: true)
        case (.rock, .ride), (.rock, .rideBell):
            return Voice(hp: 180, eqs: [EQ(f: 500, db: 1.4, q: 0.8), EQ(f: 2800, db: 1.0, q: 0.8), EQ(f: 9000, db: -1.4, q: 0.7)],
                         room: 0.06, roomBright: true)
        case (.rock, .crash):
            return Voice(hp: 180, eqs: [EQ(f: 450, db: -0.8, q: 0.8), EQ(f: 6500, db: 1.4, q: 0.7)],
                         room: 0.07, roomBright: true)
        case (.brushes, .ride), (.brushes, .rideBell):
            return Voice(hp: 170, lp: 8800, lpPasses: 2,
                         eqs: [EQ(f: 700, db: 1.0, q: 0.8), EQ(f: 2400, db: 1.2, q: 0.75), EQ(f: 4600, db: 2.0, q: 0.7), EQ(f: 9000, db: -2.8, q: 0.65)],
                         room: 0.055, roomBright: false)
        case (.brushes, .crash):
            return Voice(hp: 180, lp: 7600, lpPasses: 2,
                         eqs: [EQ(f: 800, db: 0.8, q: 0.8), EQ(f: 2600, db: 1.0, q: 0.75), EQ(f: 5200, db: 0.6, q: 0.7), EQ(f: 8800, db: -3.4, q: 0.65)],
                         room: 0.06, roomBright: false)
        case (.world, .crash):
            return Voice(hp: 90, lp: 2300, lpPasses: 1,
                         eqs: [EQ(f: 280, db: 5.2, q: 0.75), EQ(f: 430, db: 3.6, q: 0.8), EQ(f: 900, db: 0.4, q: 0.8), EQ(f: 1800, db: -2.4, q: 0.8)],
                         room: 0.12, roomBright: false)
        case (.worldPlus, .crash):
            return Voice(hp: 160, lp: 6400, lpPasses: 1,
                         eqs: [EQ(f: 620, db: 1.2, q: 0.8), EQ(f: 2800, db: -0.4, q: 0.8), EQ(f: 4200, db: 1.2, q: 0.75), EQ(f: 7500, db: -1.8, q: 0.7)],
                         room: 0.09, roomBright: false)
        case (.world, .ride), (.worldPlus, .ride):
            return Voice(hp: 420, eqs: [EQ(f: 700, db: -2.8, q: 0.8), EQ(f: 1650, db: 2.6, q: 0.75), EQ(f: 2900, db: 2.8, q: 0.75),
                                       EQ(f: 4800, db: 3.4, q: 0.7), EQ(f: 9500, db: -3.4, q: 0.7)],
                         room: 0.025, roomBright: false, damp: 0.12, dampStart: 0.05, dampTime: 0.14)
        case (.world, .rideBell):
            return Voice(hp: 240, eqs: [EQ(f: 1200, db: 3.4, q: 0.75), EQ(f: 1750, db: 4.0, q: 0.75), EQ(f: 4200, db: -2.6, q: 0.75), EQ(f: 9000, db: -4.4, q: 0.7)],
                         room: 0.025, roomBright: false, damp: 0.16, dampStart: 0.06, dampTime: 0.14)
        case (.worldPlus, .rideBell):
            return Voice(hp: 300, eqs: [EQ(f: 1600, db: 2.6, q: 0.8), EQ(f: 3200, db: 1.2, q: 0.75), EQ(f: 5600, db: 0.6, q: 0.75), EQ(f: 9800, db: -6.4, q: 0.62)],
                         room: 0.025, roomBright: false, damp: 0.16, dampStart: 0.06, dampTime: 0.14)
        case (_, .ride), (_, .rideBell), (_, .crash):
            return Voice(hp: 160, eqs: [EQ(f: 420, db: -1.2, q: 0.8), EQ(f: 8000, db: 1.1, q: 0.7)],
                         room: 0.14, roomBright: true)
        case (.standard, .tomHigh):
            return Voice(hp: 48, eqs: [EQ(f: 115, db: 1.8, q: 0.85), EQ(f: 340, db: -1.6, q: 1.0), EQ(f: 2400, db: 1.4, q: 1.0)],
                         sat: 0.08, punch: 0.16, room: 0.05)
        case (.standard, .tomMid), (.standard, .tomLow):
            return Voice(hp: 48, eqs: [EQ(f: 115, db: 1.8, q: 0.85), EQ(f: 340, db: -1.6, q: 1.0), EQ(f: 2400, db: 1.4, q: 1.0)],
                         sat: 0.08, punch: 0.16, room: 0.05, damp: 0.34, dampStart: 0.06, dampTime: 0.24)
        case (.rock, .tomHigh), (.rock, .tomMid), (.rock, .tomLow):
            return Voice(hp: 50, eqs: [EQ(f: 110, db: 2.2, q: 0.85), EQ(f: 380, db: -1.4, q: 1.0), EQ(f: 2600, db: 1.6, q: 1.0)],
                         sat: 0.1, punch: 0.18, room: 0.04)
        case (.brushes, .tomHigh), (.brushes, .tomMid), (.brushes, .tomLow):
            return Voice(hp: 42, eqs: [EQ(f: 110, db: 1.2, q: 0.9), EQ(f: 380, db: -1.2, q: 1.0), EQ(f: 2400, db: -0.6, q: 1.0)],
                         sat: 0.04, punch: 0.04, room: 0.05)
        case (.world, .tomHigh), (.world, .tomMid), (.world, .tomLow):
            return Voice(hp: 40, eqs: [EQ(f: 88, db: 1.0, q: 0.85), EQ(f: 260, db: -1.6, q: 0.9), EQ(f: 1800, db: -1.4, q: 1.0)],
                         sat: 0.04, punch: 0.04, room: 0.04, damp: 0.3, dampStart: 0.14, dampTime: 0.24)
        case (.worldPlus, .tomHigh):
            return Voice(hp: 55, eqs: [EQ(f: 150, db: 1.2, q: 0.85), EQ(f: 320, db: -0.8, q: 0.9), EQ(f: 1800, db: -1.0, q: 1.0)],
                         sat: 0.04, punch: 0.05, room: 0.04, damp: 0.28, dampStart: 0.08, dampTime: 0.18)
        case (.worldPlus, .tomMid):
            return Voice(hp: 48, eqs: [EQ(f: 130, db: 1.0, q: 0.85), EQ(f: 300, db: -0.8, q: 0.9), EQ(f: 1800, db: -1.0, q: 1.0)],
                         sat: 0.04, punch: 0.05, room: 0.04, damp: 0.28, dampStart: 0.1, dampTime: 0.2)
        case (.worldPlus, .tomLow):
            return Voice(hp: 40, eqs: [EQ(f: 88, db: 1.0, q: 0.85), EQ(f: 240, db: -1.4, q: 0.9), EQ(f: 1800, db: -1.2, q: 1.0)],
                         sat: 0.04, punch: 0.04, room: 0.04, damp: 0.3, dampStart: 0.14, dampTime: 0.22)
        case (.world, .rim):
            return Voice(hp: 80, lp: 4200, eqs: [EQ(f: 180, db: -1.0, q: 0.85), EQ(f: 320, db: -2.4, q: 0.8), EQ(f: 700, db: 1.6, q: 0.8), EQ(f: 1400, db: 0.8, q: 0.85)],
                         room: 0.045, damp: 0.3, dampStart: 0.1, dampTime: 0.18)
        case (.worldPlus, .rim):
            return Voice(hp: 70, eqs: [EQ(f: 180, db: -1.4, q: 0.85), EQ(f: 320, db: -3.2, q: 0.8), EQ(f: 700, db: 2.4, q: 0.8), EQ(f: 1400, db: 1.6, q: 0.85)],
                         room: 0.04, damp: 0.26, dampStart: 0.12, dampTime: 0.2)
        case (.world, .tambourine), (.worldPlus, .tambourine):
            return Voice(hp: 420, eqs: [EQ(f: 4500, db: -2.0, q: 0.8), EQ(f: 7000, db: 2.6, q: 0.68), EQ(f: 11000, db: 3.0, q: 0.62)],
                         room: 0.03, roomBright: true, align: true)
        case (.worldPlus, .shaker):
            return Voice(hp: 700, lp: 12000, eqs: [EQ(f: 4200, db: 1.4, q: 0.8), EQ(f: 9000, db: -1.4, q: 0.7)],
                         room: 0.02, roomBright: true, align: true)
        case (.world, .maracas):
            return Voice(hp: 700, lp: 7800, lpPasses: 2,
                         eqs: [EQ(f: 2800, db: 0.6, q: 0.8), EQ(f: 5200, db: -2.4, q: 0.75), EQ(f: 8000, db: -3.0, q: 0.7)],
                         room: 0.035, roomBright: false)
        case (_, .tomHigh), (_, .tomMid), (_, .tomLow):
            return Voice(hp: 45, eqs: [EQ(f: 120, db: 1.6, q: 0.9), EQ(f: 350, db: -1.0, q: 1.0), EQ(f: 2800, db: 1.2, q: 1.0)],
                         sat: 0.08, punch: 0.12, room: 0.1)
        case (_, .rim), (_, .clap), (_, .cowbell), (_, .shaker), (_, .tambourine), (_, .maracas):
            return Voice(hp: 120, eqs: [EQ(f: 3500, db: 1.2, q: 0.9)], room: 0.06, roomBright: true)
        case (.brushes, .brushSweep):
            return Voice(hp: 140, lp: 8200, lpPasses: 2,
                         eqs: [EQ(f: 1800, db: 1.2, q: 0.8), EQ(f: 4200, db: 1.4, q: 0.75), EQ(f: 8500, db: -3.2, q: 0.7)],
                         room: 0.04)
        case (_, .brushSweep):
            return Voice(hp: 80, eqs: [EQ(f: 4000, db: 0.8, q: 0.8)], room: 0.08)
        }
    }

    private static func biquad(_ x: inout [Float], b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        for i in x.indices {
            let v = Double(x[i])
            let y = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = v; y2 = y1; y1 = y
            x[i] = Float(y)
        }
    }

    private static func highpass(_ x: inout [Float], rate: Double, freq: Double) {
        let w = 2 * Double.pi * freq / rate, c = cos(w), s = sin(w), alpha = s / (2 * 0.707)
        let b0 = (1 + c) / 2, b1 = -(1 + c), b2 = (1 + c) / 2
        let a0 = 1 + alpha, a1 = -2 * c, a2 = 1 - alpha
        biquad(&x, b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    private static func lowpass(_ x: inout [Float], rate: Double, freq: Double) {
        let w = 2 * Double.pi * freq / rate, c = cos(w), s = sin(w), alpha = s / (2 * 0.707)
        let b0 = (1 - c) / 2, b1 = 1 - c, b2 = (1 - c) / 2
        let a0 = 1 + alpha, a1 = -2 * c, a2 = 1 - alpha
        biquad(&x, b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    private static func damp(_ x: inout [Float], rate: Double, start: Double, time: Double, end: Float) {
        let a = Int(start * rate)
        let n = max(1, Int(time * rate))
        guard a < x.count else { return }
        for i in a..<x.count {
            let t = min(1, Float(i - a) / Float(n))
            x[i] *= 1 - (1 - end) * t
        }
    }

    /// Some hats swell into the chick. Start the stored hit on that chick so it lands with the kit.
    private static func alignOnset(_ L: inout [Float], _ R: inout [Float], rate: Double) {
        let limit = min(L.count, Int(0.16 * rate))
        guard limit > 8 else { return }
        var peak: Float = 0
        var peakAt = 0
        for i in 0..<limit {
            let v = max(abs(L[i]), abs(R[i]))
            if v > peak { peak = v; peakAt = i }
        }
        guard peak > 0, peakAt > Int(0.012 * rate) else { return }
        let thr = peak * 0.25
        var first = peakAt
        while first > 0 && max(abs(L[first]), abs(R[first])) >= thr { first -= 1 }
        let start = max(0, first - Int(0.002 * rate))
        guard start > Int(0.004 * rate) else { return }
        L.removeFirst(start)
        R.removeFirst(start)
    }

    /// Keep the chosen band from collapsing right after the stick, without lengthening the whole hit.
    private static func weight(_ x: inout [Float], rate: Double, low: Double, high: Double,
                               hold: Double, decay: Double, amount: Float) {
        var band = x
        if low > 20 { highpass(&band, rate: rate, freq: low) }
        lowpass(&band, rate: rate, freq: high)
        let follow = Float(exp(-1 / (rate * 0.006)))
        var env = [Float](repeating: 0, count: x.count)
        var acc: Float = 0
        var peak: Float = 0
        for i in x.indices {
            let v = abs(band[i])
            acc = v > acc ? v : follow * acc + (1 - follow) * v
            env[i] = acc
            if acc > peak { peak = acc }
        }
        guard peak > 1e-6 else { return }
        let holdN = Int(hold * rate)
        let decayN = max(1, Int(decay * rate))
        for i in x.indices {
            let target: Float
            if i < holdN { target = peak }
            else if i < holdN + decayN { target = peak * (1 - Float(i - holdN) / Float(decayN)) }
            else { target = 0 }
            var gain: Float = 1
            if env[i] > peak * 0.03 && target > env[i] {
                gain = min(3.4, target / env[i])
            }
            x[i] += amount * band[i] * (gain - 1)
        }
    }

    private static func peak(_ x: inout [Float], rate: Double, freq: Double, gainDB: Double, q: Double) {
        let a = pow(10, gainDB / 40), w = 2 * Double.pi * freq / rate
        let c = cos(w), s = sin(w), alpha = s / (2 * q)
        let b0 = 1 + alpha * a, b1 = -2 * c, b2 = 1 - alpha * a
        let a0 = 1 + alpha / a, a1 = -2 * c, a2 = 1 - alpha / a
        biquad(&x, b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    private static func saturate(_ x: inout [Float], amount: Float) {
        let d = 1 + amount * 2.2
        let n = tanh(d)
        for i in x.indices { x[i] = tanh(x[i] * d) / n }
    }

    /// Lift the first 7 ms a little against the body, so the hit stays forward after EQ.
    private static func punch(_ x: inout [Float], rate: Double, amount: Float) {
        let n = min(x.count, Int(0.007 * rate))
        guard n > 1 else { return }
        for i in 0..<n {
            let t = Float(i) / Float(n)
            x[i] *= 1 + amount * (1 - t)
        }
    }

    /// Short stereo room: a few early reflections, darker on drums, brighter on cymbals.
    private static func room(_ L: inout [Float], _ R: inout [Float], rate: Double, mix: Float, bright: Bool) {
        let taps: [(Double, Float, Float)] = bright
            ? [(0.013, 0.55, 0.28), (0.021, 0.22, 0.48), (0.034, 0.32, 0.18), (0.049, 0.14, 0.30)]
            : [(0.011, 0.62, 0.30), (0.019, 0.26, 0.54), (0.031, 0.34, 0.16), (0.046, 0.12, 0.28)]
        let extra = Int(0.06 * rate)
        L.append(contentsOf: repeatElement(0, count: extra))
        R.append(contentsOf: repeatElement(0, count: extra))
        var outL = L, outR = R
        let damp: Float = bright ? 0.0 : 0.15
        for (ms, gL, gR) in taps {
            let d = Int(ms * rate)
            guard d > 0, d < L.count else { continue }
            for i in d..<L.count {
                let srcL = L[i - d], srcR = R[i - d]
                outL[i] += mix * gL * (srcL * (1 - damp) + srcR * damp)
                outR[i] += mix * gR * (srcR * (1 - damp) + srcL * damp)
            }
        }
        L = outL; R = outR
    }
}
