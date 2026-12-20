import XCTest
@testable import OpenCircuitKit

final class SleepOnsetReviewProbeTests: XCTestCase {
    private let step = 150
    private let nightEpoch = 1_735_682_400 // 2024-12-31 22:00 UTC; counters add one day
    private let dayEpoch = 1_735_650_000 // 2024-12-31 13:00 UTC; run with TZ=UTC
    private let lead = 8

    private func record(_ offset: Int, hr: Int, motion: UInt8, vitals: Bool) throws -> BulkRecord {
        var bytes = [UInt8](repeating: 0, count: 23)
        let counter = UInt32(86_400 + offset)
        for index in 0..<4 {
            bytes[index] = UInt8(truncatingIfNeeded: counter >> ((3 - index) * 8))
        }
        bytes[4] = UInt8(hr)
        // Activity epochs also carry the value. Only the SpO2 layout supplies hrvRMSSD.
        bytes[5] = 45
        bytes[8] = vitals ? 0x62 : 0x12
        let motionSlots: [UInt8] = motion == 1 ? [1, 1, 1, 1, 1] : [0, 25, 30, 20, 25]
        for (index, value) in motionSlots.enumerated() { bytes[10 + index] = value }
        return try XCTUnwrap(BulkRecord(bytes))
    }

    private func records(prefix: [Int], core: Int, vitalsAt: (Int) -> Bool,
                         missing: Int? = nil, jitter: Bool = false, tail: Int = 8) throws -> [BulkRecord] {
        let still = prefix + Array(repeating: 50, count: core)
        return try (-lead..<(still.count + tail)).compactMap { index in
            if missing == index { return nil }
            let inside = still.indices.contains(index)
            let offset = jitter && inside ? [0, 12, -7, 4][index % 4] : 0
            return try record((index + lead) * step + offset, hr: inside ? still[index] : 75,
                              motion: inside ? 1 : 20, vitals: inside && vitalsAt(index))
        }
    }

    private func describe(_ name: String, records: [BulkRecord]) throws {
        let first = records[lead].date(epoch: nightEpoch)
        let stages = SleepStaging.classify(from: records, epoch: nightEpoch)
        let timing = try XCTUnwrap(SleepStaging.sleepWindow(stages), name)
        let totals = SleepStaging.stageTotals(stages)
        let awake = totals[.awake, default: 0]
        let asleep = totals[.asleepCore, default: 0] + totals[.asleepDeep, default: 0]
            + totals[.asleepREM, default: 0]
        print("PR449 \(name) onset=\(timing.onset.timeIntervalSince(first) / 60) awake=\(awake / 60) asleep=\(asleep / 60) rem=\(totals[.asleepREM, default: 0] / 60)")
    }

    func testNightSweepAndQuietWake() throws {
        for length in 10...48 {
            let prefix = Array(repeating: 62, count: length) + Array(repeating: 56, count: 4)
            for spacing in [0, 4, 2] {
                let input = try records(prefix: prefix, core: 208 - prefix.count) { index in
                    if index >= prefix.count { return index % 2 == 0 }
                    return spacing > 0 && index % spacing == 0
                }
                try describe("plateau-\(length)-spacing-\(spacing)", records: input)
            }
        }
        for length in [24, 47] {
            let prefix = (0..<length).map { 66 - 14 * $0 / (length - 1) + [0, 1, -1][$0 % 3] }
            let input = try records(prefix: prefix, core: 160, vitalsAt: { $0 % 2 == 0 }, jitter: true)
            try describe("ramp-\(length)-jitter", records: input)
        }
        for length in [12, 18, 24] {
            let prefix = Array(repeating: 66, count: 11) + Array(repeating: 60, count: length)
            for spacing in [0, 2] {
                let input = try records(prefix: prefix, core: 160) { index in
                    (index >= prefix.count || spacing == 2) && index % 2 == 0
                }
                try describe("still-awake-shape-\(length)-spacing-\(spacing)", records: input)
            }
        }
    }

    func testMissedReadAndJitter() throws {
        let prefix = Array(repeating: 62, count: 40)
        for jitter in [false, true] {
            for missingRead in [false, true] {
                let input = try records(prefix: prefix, core: 160, vitalsAt: {
                    $0 % 2 == 0 && ((2..<18).contains($0) || $0 >= 40) && (!missingRead || $0 != 16)
                }, jitter: jitter)
                XCTAssertEqual(input.dropFirst(lead + 2).prefix(16).filter { $0.hrvRMSSD != nil }.count,
                               missingRead ? 7 : 8)
                try describe("read-\(missingRead ? 7 : 8)-jitter-\(jitter)", records: input)
            }
        }
        let input = try records(prefix: prefix, core: 160, vitalsAt: { $0 % 2 == 0 },
                                missing: 14, jitter: true)
        try describe("ongoing-cadence-one-missing-epoch", records: input)
    }

    func testDaytimeNapCaller() throws {
        for length in [20, 24] {
            for spacing in [4, 2] {
                let prefix = Array(repeating: 62, count: length)
                let input = try records(prefix: prefix, core: 24, vitalsAt: { index in
                    if index >= prefix.count { return index % 2 == 0 }
                    return index % spacing == 0
                }, tail: 32)
                let naps = NapDetection.ringNaps(from: .init(records: input, headIsRetentionCut: false),
                                                 epoch: dayEpoch)
                print("PR449 nap-\(length)-spacing-\(spacing) count=\(naps.count) asleep=\(naps.map { $0.asleep / 60 })")
                XCTAssertLessThanOrEqual(naps.count, 1)
                if spacing == 2 { XCTAssertEqual(naps.count, 1) }
            }
        }
    }

    #if PR449_PROTECTION_WINDOW
    func testTrimSearchStartsBeforeTheHorizon() {
        for cut in [47, 48, 49] {
            let hr = Array(repeating: 62.0, count: cut) + Array(repeating: 50.0, count: 160)
            let absent = Array(repeating: false, count: hr.count)
            var awake = absent
            SleepStaging.markDescentOnsetAwake(&awake, smHR: hr, motionAwake: absent,
                                               vitals: absent, floor: 50, tuning: .default)
            XCTAssertEqual(awake.prefix { $0 }.count, cut == 47 ? 47 : 0, "cut=\(cut)")
        }
    }

    func testWindowThatIncludesTheCutCannotProtectWindDown() {
        for cut in [15, 16, 17, 40] {
            let hr = Array(repeating: 62.0, count: cut) + Array(repeating: 50.0, count: 160)
            let motion = Array(repeating: false, count: hr.count)
            // Seven reads before the cut. The eighth is exactly at the cut; the final
            // wholly-before window falls one short, even when the outer size check has passed.
            let reads = (1...7).map { cut - 2 * $0 } + [cut]
            let vitals = hr.indices.map { reads.contains($0) }
            var awake = motion
            SleepStaging.markDescentOnsetAwake(&awake, smHR: hr, motionAwake: motion,
                                               vitals: vitals, floor: 50, tuning: .default)
            XCTAssertEqual(awake.prefix { $0 }.count, cut, "cut=\(cut)")
        }
    }
    #endif
}
