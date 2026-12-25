import XCTest
@testable import NOOP_Staging

/// #736: the Sleep tab showed the WRONG bedtime (the earliest pre-sleep fragment, e.g. 21:41) while the
/// pencil edit targeted the night's MAIN block — so the displayed onset and the edit target were different
/// fragments and editing couldn't move the shown bedtime. The fix aligns the displayed onset to the same
/// fragment the edit targets by skipping a leading SPURIOUS pre-onset awake stub (BRIEF + essentially
/// sleepless). These golden tests pin that rule on the pure helpers so a regression can't slip past the
/// view internals. The Android twin lives in SleepScreen's isPreOnsetAwakeStub.
final class SleepOnsetStubTests: XCTestCase {

    // MARK: - isPreOnsetAwakeStub (the per-fragment rule)

    /// A brief, all-awake leading block (15 min, 0 asleep) IS a spurious pre-onset stub.
    func testBriefAllAwakeIsStub() {
        XCTAssertTrue(SleepNightDecode.isPreOnsetAwakeStub(spanMin: 15, asleepMin: 0))
    }

    /// A short block that already holds real sleep (12 min span, 8 asleep) is NOT a stub — it's sleep.
    func testShortButAsleepIsNotStub() {
        XCTAssertFalse(SleepNightDecode.isPreOnsetAwakeStub(spanMin: 12, asleepMin: 8))
    }

    /// THE #736 SHAPE: a LONG all-awake pre-sleep block (the reporter's 21:41 → 00:27, ~2h45m, 0 asleep) IS a
    /// spurious stub — a multi-hour lie-in before sleep is not part of the night, so it must drop off the
    /// displayed bedtime. The tight old cap missed this; the sleepless test is what keeps it safe.
    func testLongAllAwakePreSleepBlockIsStub() {
        XCTAssertTrue(SleepNightDecode.isPreOnsetAwakeStub(spanMin: 165, asleepMin: 0))
    }

    /// A truly absurd all-day awake block (> cap) is NOT silently swallowed — the cap is the only guard left.
    func testBeyondCapIsNotStub() {
        XCTAssertFalse(SleepNightDecode.isPreOnsetAwakeStub(spanMin: SleepNightDecode.preOnsetStubMaxMin + 1, asleepMin: 0))
    }

    /// Boundary: exactly at both thresholds (cap span, 3 asleep) still counts as a stub (inclusive <=).
    func testAtThresholdsIsStub() {
        XCTAssertTrue(SleepNightDecode.isPreOnsetAwakeStub(spanMin: SleepNightDecode.preOnsetStubMaxMin,
                                                    asleepMin: SleepNightDecode.preOnsetStubAsleepMaxMin))
    }

    /// Just over the asleep threshold (4 min asleep) is real sleep, not a stub.
    func testJustOverAsleepThresholdIsNotStub() {
        XCTAssertFalse(SleepNightDecode.isPreOnsetAwakeStub(spanMin: 10,
                                                     asleepMin: SleepNightDecode.preOnsetStubAsleepMaxMin + 1))
    }

    /// #259: a leading fragment carrying SOME sleep (over the 3-min sleepless cap) but MINOR relative to the
    /// main block (below the fraction of the group's largest asleep span) is a spurious lead and IS a stub.
    /// Without a reference (default 0) the relative test is OFF, so the same fragment is NOT a stub — existing
    /// callers stay byte-identical.
    func testMinorRelativeLeadingFragmentIsStub() {
        // 30 min span, 10 asleep; main block asleep 400 -> 10 < 0.15*400 = 60 -> spurious.
        XCTAssertTrue(SleepNightDecode.isPreOnsetAwakeStub(spanMin: 30, asleepMin: 10, refAsleepMin: 400))
        XCTAssertFalse(SleepNightDecode.isPreOnsetAwakeStub(spanMin: 30, asleepMin: 10))
    }

    /// #259 guard: a substantial earlier sleep (comparable to the main block) is a genuine biphasic first
    /// sleep and is NEVER dropped, even with a reference size.
    func testSubstantialBiphasicFragmentIsNotStubEvenWithRef() {
        // 90 asleep vs main block 240 -> 90 >= 0.15*240 = 36 -> kept.
        XCTAssertFalse(SleepNightDecode.isPreOnsetAwakeStub(spanMin: 100, asleepMin: 90, refAsleepMin: 240))
    }


    // MARK: - nightOnsetIndex (which fragment supplies the displayed bedtime)






    // MARK: - Real-night regression: a genuine short first sleep is NOT a spurious lead


    /// The per-fragment rule: a real 34-min sleep episode beside a 340-min main is NOT a stub, even though
    /// it is under 15% of the main (the old relative test's flaw for long nights). The floor is what keeps it.
    func testRealFirstSleepFragmentIsNotStub() {
        XCTAssertFalse(SleepNightDecode.isPreOnsetAwakeStub(spanMin: 66.8, asleepMin: 34, refAsleepMin: 340))
    }

    /// Floor boundary: a fragment carrying at least `preOnsetStubMinorAsleepFloorMin` asleep minutes is a
    /// real sleep episode and never a spurious lead, whatever the main block's size.
    func testAtMinorAsleepFloorIsNotStub() {
        XCTAssertFalse(SleepNightDecode.isPreOnsetAwakeStub(spanMin: 40,
                                                     asleepMin: SleepNightDecode.preOnsetStubMinorAsleepFloorMin,
                                                     refAsleepMin: 1000))
    }

    /// The floor does NOT reopen #736/#259: a tiny stray sleep lead (10 asleep, under the floor AND under
    /// 15% of a big main) is still a spurious lead, so those goldens above stay green.
    func testTinyStrayLeadStillStubUnderFloor() {
        XCTAssertTrue(SleepNightDecode.isPreOnsetAwakeStub(spanMin: 30, asleepMin: 10, refAsleepMin: 400))
    }
}
