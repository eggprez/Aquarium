// The numbers Auto quality runs on, pinned. The Apple app is the reference
// and this app a hand port of it; the two drifted once already (holds of five
// minutes here and ten there, 0.7 here where a climb is sized at 0.75 of that
// there, a different ladder). This table is word for word the one in the
// Apple app's test, `AutoSharedNumbersTests`
// (../../../Aquarium/AquariumTests/Shared/AutoSharedNumbersTests.swift): a
// number changed in one app fails that app's test until the table is changed,
// and the table is changed in both files or neither.
//
// Times are seconds, sizes megabits a second (megabytes for the speed check's
// downloads), read-aheads seconds, the rest shares or counts. What the two
// apps do differently on purpose is not here; it is listed in TESTING.md
// ("Auto quality: where Linux and Apple differ").
import { describe, expect, it } from "vitest";

// BEGIN SHARED TABLE (identical in AutoSharedNumbersTests.swift)
const SHARED = `
ladderMbps 36 20 16 10 5 2.5
ladderWidths 3840 2560 1920 1920 1280 854
ladderHeights 2160 1440 1080 1080 720 480
copyMarginMbps 1.5
copyCeilingLimitMbps 120
headroom 0.7
climbShare 0.75
stallWindow 60
stallsToDrop 2
sameStall 5
longStall 8
startupGrace 15
switchCooldown 45
manualGrace 90
seekGrace 12
seekRefillLimit 30
seekJump 5
dropWindow 20
dropsToDrop 120
healthyRunway 12
upshiftAfter 300
blindRetry 60
vetoReadingFresh 45
upshiftProbation 90
holdTimes 600 1200 2400
lowRunway 10
drainBy 2
drainSettle 5
handOverRunwayMPV 40
drainDeficit 1
blindFall 0.15
blindFloor 8
blindShare 0.3
trailSpan 6
longTrailSpan 20
longTrailSettle 15
fallShowedFor 60
lowStuck 20
vanishRate 2.5
vanishSlack 3
refillMargin 1.2
checkAfter 75
checkBackoff 120 240 480 600
freeReadingFresh 120
checkQuietWait 20
stepMemory 600
lineMemory 14400
slowOpening 25
openingJudgedAfter 8
earlyStallJudgedAfter 4
speedCheckMB 8
speedCheckShortRead 1.5
speedCheckLongerMB 50
fastHalfLife 3
slowHalfLife 15
longestGap 5
readingsNeeded 3
staleAfter 60
recentSpan 90
lowShare 0.35
recentNeeded 8
sparseSpan 600
checkSpan 900
sparseNeeded 3
pairSpan 300
pairAgreement 0.7
`;
// END SHARED TABLE

function table(): Record<string, number[]> {
  const out: Record<string, number[]> = {};
  for (const line of SHARED.trim().split("\n")) {
    const [name, ...values] = line.trim().split(/\s+/);
    out[name!] = values.map(Number);
  }
  return out;
}

describe("the numbers shared with the Apple app", () => {
  it("are the ones in the table, every one of them", async () => {
    const { POLICY_NUMBERS } = await import("../../src/adaptive");
    const { ESTIMATOR_NUMBERS } = await import("../../src/throughput");
    const mine: Record<string, number[]> = { ...POLICY_NUMBERS, ...ESTIMATOR_NUMBERS };
    const shared = table();
    expect(Object.keys(mine).sort()).toEqual(Object.keys(shared).sort());
    for (const [name, values] of Object.entries(shared)) expect(mine[name], name).toEqual(values);
  });

  it("the table has no line twice and nothing that isn't a number", () => {
    const lines = SHARED.trim().split("\n");
    expect(new Set(lines.map((l) => l.split(" ")[0])).size).toBe(lines.length);
    for (const values of Object.values(table())) {
      expect(values.length).toBeGreaterThan(0);
      for (const v of values) expect(Number.isFinite(v)).toBe(true);
    }
  });
});
