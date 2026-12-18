@testable import AppBundle
import Foundation
import Testing

struct ConfigComparisonTests {
    @Test(arguments: ["json5", "json", "toml"])
    func editorComparesAProtectedCopyToTheActualProfile(ext: String) async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: "Airframe test \(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let profile = folder.appending(path: "Filip's $profile.\(ext)")
        let text = ext == "toml" ? "start-at-login = true # test override\n" : "{'start-at-login':true}\n"
        try Data(text.utf8).write(to: profile)
        let reference = ext == "toml" ? defaultConfigUrl : airframeConfigTemplateURL
        let comparison = try #require(try ConfigComparison(active: profile, source: text))
        defer {
            comparison.close()
            #expect(!fm.fileExists(atPath: comparison.directory.path))
            #expect((try? String(contentsOf: profile, encoding: .utf8)) == text)
        }
        #expect(!comparison.usesSnapshot && comparison.loaded == profile)
        #expect(try Data(contentsOf: comparison.baseline) == Data(contentsOf: reference))
        #expect(comparison.baseline != reference)
        #expect(comparison.arguments == ["--reuse-window", "--wait", "--diff", comparison.baseline.path, profile.path])
        let attrs = try fm.attributesOfItem(atPath: comparison.baseline.path)
        #expect(attrs[.posixPermissions] as? Int == 0o400)
        let directory = try fm.attributesOfItem(atPath: comparison.directory.path)
        #expect(directory[.posixPermissions] as? Int == 0o700)
        let diff = try await comparison.unifiedDiff()
        #expect(diff.contains("--- Airframe Defaults") && diff.contains("+++ \(profile.lastPathComponent)"))
        #expect(diff.contains("+" + text))
        #expect(await comparison.openEditor(URL(filePath: "/usr/bin/true")))
        #expect(!(await comparison.openEditor(URL(filePath: "/usr/bin/false"))))
    }

    @Test func rejectedOrDeletedFileUsesLastAcceptedTextAndNeverWritesToProfile() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let profile = folder.appending(path: "airframe.json5")
        let accepted = "{desks:{'wrap-option-scroll':false}}\n"
        for exists in [false, true] {
            if exists { try Data("invalid draft".utf8).write(to: profile) }
            let comparison = try #require(try ConfigComparison(active: profile, source: accepted))
            defer { comparison.close() }
            #expect(comparison.usesSnapshot && comparison.loaded != profile)
            #expect(try String(contentsOf: comparison.loaded, encoding: .utf8) == accepted)
            let diff = try await comparison.unifiedDiff()
            #expect(!diff.contains("invalid draft") && diff.contains("+" + accepted))
            #expect(fm.fileExists(atPath: profile.path) == exists)
            if exists { #expect(try String(contentsOf: profile, encoding: .utf8) == "invalid draft") }
            #expect(!(await comparison.openEditor(folder.appending(path: "missing editor"))))
        }
    }

    @Test func identicalSourcesDoNotNeedAnEditor() throws {
        for template in [airframeConfigTemplateURL, defaultConfigUrl] {
            let text = try String(contentsOf: template, encoding: .utf8)
            #expect(try ConfigComparison(active: template, source: text) == nil)
        }
    }
}
