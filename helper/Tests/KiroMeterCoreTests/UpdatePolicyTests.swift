import Foundation
import Testing

@testable import KiroMeterCore

@Test func releaseVersionsAreDottedIntegers() {
    #expect(UpdatePolicy.isReleaseVersion("0.1.0"))
    #expect(UpdatePolicy.isReleaseVersion("1.10"))
    #expect(!UpdatePolicy.isReleaseVersion("0.0.0"))
    #expect(!UpdatePolicy.isReleaseVersion("0.1.0-dev"))
    #expect(!UpdatePolicy.isReleaseVersion("0.2.0-rc.1"))
    #expect(!UpdatePolicy.isReleaseVersion(""))
    #expect(!UpdatePolicy.isReleaseVersion("1..2"))
}

@Test func updaterOnlyForReleaseBuildsWithARealKey() {
    let key = Data(repeating: 7, count: 32).base64EncodedString()
    let feed = "https://github.com/kairyu/kiro-meter/releases/latest/download/appcast.xml"
    #expect(UpdatePolicy.decide(["CFBundleVersion": "0.2.0", "SUPublicEDKey": key, "SUFeedURL": feed]) == .enabled)
    #expect(UpdatePolicy.decide(["CFBundleVersion": "0.2.0-dev", "SUPublicEDKey": key, "SUFeedURL": feed]) != .enabled)
    #expect(UpdatePolicy.decide(["CFBundleVersion": "0.2.0", "SUPublicEDKey": "PLACEHOLDER", "SUFeedURL": feed]) != .enabled)
    #expect(UpdatePolicy.decide(["CFBundleVersion": "0.2.0", "SUPublicEDKey": key, "SUFeedURL": "http://x/a.xml"]) != .enabled)
}

@Test func versionsCompareNumerically() {
    #expect(UpdatePolicy.compare("0.10.0", "0.9.2") == .orderedDescending)
    #expect(UpdatePolicy.compare("0.1", "0.1.0") == .orderedSame)
    #expect(UpdatePolicy.compare("0.1.0-dev", "0.1.0") == .orderedSame)
    #expect(UpdatePolicy.compare("0.1.0", "0.2.0") == .orderedAscending)
    #expect(UpdatePolicy.compare("x", "0.2.0") == nil)
}

@Test func extensionPlanFollowsVersions() {
    #expect(ExtensionPlan.decide(bundled: nil, installed: nil) == .upToDate)
    #expect(ExtensionPlan.decide(bundled: "0.2.0", installed: nil) == .offerInstall)
    #expect(ExtensionPlan.decide(bundled: "0.2.0", installed: "0.1.0") == .autoUpdate)
    #expect(ExtensionPlan.decide(bundled: "0.2.0", installed: "0.2.0") == .upToDate)
    #expect(ExtensionPlan.decide(bundled: "0.2.0", installed: "0.3.0") == .upToDate)
    // Dev builds never overwrite an installed extension on their own.
    #expect(ExtensionPlan.decide(bundled: "0.2.0-dev", installed: "0.1.0") == .upToDate)
}
