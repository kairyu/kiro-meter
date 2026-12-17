import CoreGraphics
import Foundation
import Testing

@testable import KiroMeterCore

@Test func parsesRecordAndToleratesMissingFields() throws {
    let json = #"{"v":1,"instanceId":"abc","pid":12,"workspaceName":"kiro-meter","status":"workflow-needs-you","extra":1}"#
    let r = try #require(WindowRecord.parse(Data(json.utf8), fallbackId: "f"))
    #expect(r.instanceId == "abc")
    #expect(r.pid == 12)
    #expect(r.status == .workflowNeedsYou)
    #expect(r.branch == nil)
    #expect(r.darkTheme == nil)
    #expect(r.needsReload)  // no build stamp: from before stamping
    let fresh = try #require(WindowRecord.parse(Data(#"{"workspaceName":"x","build":"kiro-meter-build:a1","stale":false}"#.utf8), fallbackId: "f"))
    #expect(!fresh.needsReload)
    let stale = try #require(WindowRecord.parse(Data(#"{"workspaceName":"x","build":"kiro-meter-build:a1","stale":true}"#.utf8), fallbackId: "f"))
    #expect(stale.needsReload)
    #expect(!r.needsAppUpdate && !fresh.needsAppUpdate)  // v 1, and v missing
    let newer = try #require(WindowRecord.parse(Data(#"{"v":2,"pid":7,"workspaceName":"x","status":"running","branch":"b","build":"kiro-meter-build:a1"}"#.utf8), fallbackId: "f"))
    #expect(newer.needsAppUpdate)
    #expect(newer.pid == 7)
    #expect(newer.status == .unknown && newer.branch == nil)  // nothing but the name is trusted
    let dark = try #require(WindowRecord.parse(Data(#"{"workspaceName":"x","themeKind":"dark"}"#.utf8), fallbackId: "f"))
    #expect(dark.darkTheme == true)
    let light = try #require(WindowRecord.parse(Data(#"{"workspaceName":"x","themeKind":"light"}"#.utf8), fallbackId: "f"))
    #expect(light.darkTheme == false)

    let odd = #"{"workspaceName":"x","status":"something-new"}"#
    let r2 = try #require(WindowRecord.parse(Data(odd.utf8), fallbackId: "f"))
    #expect(r2.instanceId == "f")
    #expect(r2.status == .unknown)

    #expect(WindowRecord.parse(Data("{".utf8), fallbackId: "f") == nil)
    #expect(WindowRecord.parse(Data(#"{"status":"idle"}"#.utf8), fallbackId: "f") == nil)
}

@Test func storeSkipsDeadPids() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(#"{"workspaceName":"alive","pid":1}"#.utf8).write(to: dir.appendingPathComponent("a.json"))
    try Data(#"{"workspaceName":"dead","pid":2}"#.utf8).write(to: dir.appendingPathComponent("b.json"))
    try Data("junk".utf8).write(to: dir.appendingPathComponent("c.json.tmp"))
    let recs = WindowRecordStore.load(from: dir, isAlive: { $0 == 1 })
    #expect(recs.map(\.workspaceName) == ["alive"])
}

@Test func matchesTitleSegments() {
    let a = WindowRecord(instanceId: "1", workspaceName: "kiro-meter")
    let b = WindowRecord(instanceId: "2", workspaceName: "anyway-connect (Workspace)")
    let c = WindowRecord(instanceId: "3", workspaceName: "kiro")
    let recs = [a, b, c]
    #expect(TitleMatcher.match(title: "product.md — kiro-meter — Untracked", records: recs) == a)
    #expect(TitleMatcher.match(title: "README.md — anyway-connect (Workspace) — Incoming Changes (modified)", records: recs) == b)
    #expect(TitleMatcher.match(title: "ai-doll", records: recs) == nil)
    #expect(TitleMatcher.match(title: "kiro-meter-notes.md — other", records: recs) == nil)
}

@Test func focusedRecordWinsForDuplicateNames() {
    let a = WindowRecord(instanceId: "1", workspaceName: "app")
    let b = WindowRecord(instanceId: "2", workspaceName: "app", focused: true)
    #expect(TitleMatcher.match(title: "x — app", records: [a, b], windowIsMain: true) == b)
    #expect(TitleMatcher.match(title: "x — app", records: [a, b], windowIsMain: false) == a)
}

@Test func guessesNameFromTitle() {
    #expect(TitleMatcher.guessName(from: "index.ts — backstage-application (Workspace)") == "backstage-application (Workspace)")
    #expect(TitleMatcher.guessName(from: "ai-doll") == "ai-doll")
}

@Test func darkColorsAreLightenedForTheCard() throws {
    let navy = try #require(RGB(hex: "#1e1e3f"))
    #expect(navy.luminance < 0.05)
    let fixed = navy.readableOnDark()
    #expect(fixed.luminance >= 0.35)
    #expect(fixed.luminance < 0.37)  // lightened only as much as needed
    #expect(fixed.b > fixed.r)  // keeps its hue

    let bright = try #require(RGB(hex: "#ffd75f"))
    #expect(bright.readableOnDark() == bright)
    #expect(RGB(hex: "nope") == nil)
}

@Test func convertsCoordinates() {
    let r = Geometry.cocoaRect(fromTopLeft: CGRect(x: 10, y: 20, width: 100, height: 50), primaryScreenHeight: 1000)
    #expect(r == CGRect(x: 10, y: 930, width: 100, height: 50))
}

@Test func holdDetectorRequiresExactComboAndNoKeys() {
    var d = HoldDetector(combo: [.control, .option])
    #expect(d.flagsChanged([.control]) == .none)
    #expect(d.flagsChanged([.control, .option]) == .arm)
    #expect(d.flagsChanged([.control, .option]) == .none)
    #expect(d.flagsChanged([.control, .option, .command]) == .disarm)
    #expect(d.flagsChanged([.control, .option]) == .arm)
    #expect(d.keyDown([.control, .option]) == .disarm)
    // still holding after a shortcut: stays off until full release
    #expect(d.flagsChanged([.control, .option]) == .none)
    #expect(d.flagsChanged([]) == .none)
    #expect(d.flagsChanged([.control, .option]) == .arm)
    #expect(d.flagsChanged([.option]) == .disarm)
}

/// Regression: typing a chat message (keys with no modifiers) and pressing Enter used to
/// leave the detector spoiled, so the first ⌃⌥ after it did nothing.
@Test func detectsAgentFocusWindow() {
    #expect(TitleMatcher.isAgentFocus(title: "Agent Focus"))
    #expect(!TitleMatcher.isAgentFocus(title: "Agent Focus.md — notes"))
    #expect(!TitleMatcher.isAgentFocus(title: "ai-doll"))
}

@Test func extraKeyTogglesWhileArmed() {
    #expect(HoldDetector.extraKey(for: [.control, .option]) == .command)
    #expect(HoldDetector.extraKey(for: [.control, .option, .command]) == .shift)
    var d = HoldDetector(combo: [.control, .option], extra: .command)
    // All three pressed together, the extra key not last: armed with the extra key held.
    #expect(d.flagsChanged([.command]) == .none)
    #expect(d.flagsChanged([.command, .option]) == .none)
    #expect(d.flagsChanged([.control, .option, .command]) == .arm)
    #expect(d.extraHeld)
    #expect(d.flagsChanged([.control, .option]) == .extraOff)
    #expect(d.keyDown([.control, .option]) == .disarm)  // a shortcut still spoils it
    #expect(!d.extraHeld)
    #expect(d.flagsChanged([]) == .none)
    #expect(d.flagsChanged([.control, .option]) == .arm)
    #expect(!d.extraHeld)
    #expect(d.flagsChanged([.control, .option, .command]) == .extraOn)
    #expect(d.flagsChanged([.control, .option, .command]) == .none)
    #expect(d.flagsChanged([.control, .option]) == .extraOff)
    #expect(d.armed)
    #expect(d.flagsChanged([.control, .option, .command]) == .extraOn)
    // Letting go of a combo key ends everything.
    #expect(d.flagsChanged([.option, .command]) == .disarm)
    #expect(!d.extraHeld)
    #expect(d.flagsChanged([.control, .option]) == .arm)
    #expect(d.flagsChanged([.control, .option, .shift]) == .disarm)
}

@Test func statusIndicatorShowsTheMostUrgentWindow() {
    func rec(_ s: KiroMeterStatus, reload: Bool = false) -> WindowRecord {
        WindowRecord(instanceId: UUID().uuidString, workspaceName: "x", status: s, needsReload: reload)
    }
    #expect(StatusIndicator.summarize([]) == .off)
    #expect(StatusIndicator.summarize([rec(.unknown), rec(.starting)]) == .off)
    #expect(StatusIndicator.summarize([rec(.idle), rec(.unknown)]) == .idle)
    #expect(StatusIndicator.summarize([rec(.idle), rec(.workflowDone)]) == .done)
    #expect(StatusIndicator.summarize([rec(.idle), rec(.running)]) == .running)
    #expect(StatusIndicator.summarize([rec(.workflowRunning), rec(.workflowFailed)]) == .failed)
    #expect(StatusIndicator.summarize([rec(.workflowFailed), rec(.waiting), rec(.running)]) == .waiting)
    #expect(StatusIndicator.summarize([rec(.workflowNeedsYou)]) == .waiting)
    #expect(StatusIndicator.summarize([rec(.running), rec(.doneUnchecked)]) == .done)
    #expect(StatusIndicator.summarize([rec(.doneUnchecked), rec(.workflowFailed)]) == .failed)
    // A window that needs a reload still reports its status.
    #expect(StatusIndicator.summarize([rec(.waiting, reload: true), rec(.running)]) == .waiting)
}

@Test func plainTypingDoesNotBlockTheNextHold() {
    var d = HoldDetector(combo: [.control, .option])
    #expect(d.keyDown([]) == .none)
    #expect(d.keyDown([]) == .none)
    #expect(d.flagsChanged([.control]) == .none)
    #expect(d.flagsChanged([.control, .option]) == .arm)
    // Shift+Enter (a modifier held while typing) still counts as a shortcut, but only
    // until everything is released.
    #expect(d.flagsChanged([]) == .disarm)
    #expect(d.flagsChanged([.shift]) == .none)
    #expect(d.keyDown([.shift]) == .none)
    #expect(d.flagsChanged([]) == .none)
    #expect(d.flagsChanged([.control, .option]) == .arm)
}
