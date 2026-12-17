import Foundation
import XCTest
@testable import aerospace_companion

final class RuntimeTests: XCTestCase {
    let owner = "/Applications/Airframe Trial.app/Contents"
    let helper = "/Applications/Airframe Trial.app/Contents/Helpers/AirframeCompanion.app"

    func testBundledHelperHasSeparateEndpointAndLaunchesItsExactPath() {
        let path = helper + "/Contents/MacOS/aerospace-companion"
        let runtime = CompanionRuntime(bundleID: "dev.pacurar.airframe.companion",
                                       executable: URL(fileURLWithPath: path), environment: [:])
        XCTAssertEqual(runtime.controlPort, "dev.pacurar.airframe.companion.control")
        XCTAssertEqual(CompanionRuntime.preferencesDomain, "dev.aerospace-companion")
        let daemon = runtime.daemonProcess(show: true, browser: true)
        XCTAssertEqual(daemon.executableURL?.path, "/usr/bin/open")
        XCTAssertEqual(daemon.arguments, ["-g", "-n", helper, "--args", "daemon", "--show", "--browser"])
    }

    func testSymlinkToNestedHelperKeepsItsPrivatePort() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/fixture-" + UUID().uuidString)
        let app = root.appendingPathComponent("Airframe.app/Contents/Helpers/AirframeCompanion.app")
        let binary = app.appendingPathComponent("Contents/MacOS/aerospace-companion")
        let link = root.appendingPathComponent("aerospace-companion")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let info = ["CFBundleIdentifier": "dev.pacurar.airframe.companion", "CFBundlePackageType": "APPL",
                    "CFBundleExecutable": "aerospace-companion"]
        let data = try PropertyListEncoder().encode(info)
        try data.write(to: app.appendingPathComponent("Contents/Info.plist"))
        try Data().write(to: binary)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: binary)
        let runtime = CompanionRuntime(bundleID: nil, executable: link, environment: [:])
        XCTAssertEqual(runtime.controlPort, "dev.pacurar.airframe.companion.control")
        XCTAssertEqual(runtime.daemonProcess(show: false, browser: false).arguments?[2], app.resolvingSymlinksInPath().path)
    }

    func testStandaloneClientStillFindsItsExistingDaemonAndExactExecutable() {
        for id: String? in [nil, "dev.aerospace-companion"] {
            let executable = URL(fileURLWithPath: "/tmp/aerospace-companion")
            let runtime = CompanionRuntime(bundleID: id, executable: executable, environment: [:])
            XCTAssertEqual(runtime.controlPort, "dev.aerospace-companion.control")
            let daemon = runtime.daemonProcess(show: false, browser: false)
            XCTAssertEqual(daemon.executableURL, executable.resolvingSymlinksInPath())
            XCTAssertEqual(daemon.arguments, ["daemon"])
        }
    }

    func testChildProcessesDoNotInheritAirframeShimOrFocus() {
        let bin = owner + "/Resources/bin"
        let inherited = [
            "PATH": "\(bin):/opt/homebrew/bin:\(bin)/:/Users/test/.local/bin:/usr/bin",
            "AIRFRAME_CLI": bin + "/airframe", "AEROSPACE_WINDOW_ID": "22",
            "AEROSPACE_WORKSPACE": "C", "AEROSPACE_FOCUSED_WORKSPACE": "C", "AEROSPACE_PREV_WORKSPACE": "D",
            "CUSTOM_VALUE": "preserved"
        ]
        for id in ["dev.pacurar.airframe.companion", "dev.aerospace-companion"] {
            let runtime = CompanionRuntime(bundleID: id, executable: URL(fileURLWithPath: helper + "/Contents/MacOS/test"),
                                           environment: inherited)
            let expected = ["PATH": "/opt/homebrew/bin:/Users/test/.local/bin:/usr/bin", "CUSTOM_VALUE": "preserved"]
            XCTAssertEqual(runtime.daemonProcess(show: true, browser: false).environment, expected)
            XCTAssertEqual(runtime.childProcess().environment, expected)
        }
    }
}
