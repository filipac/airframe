@testable import AppBundle
import Foundation
import Testing

struct WindowDeckBadgesTest {
    private let appURL = URL(fileURLWithPath: "/Applications/Example.app", isDirectory: true)

    @Test func preservesDockLabelsAndDoesNotInventCounts() {
        for empty in [nil, "", "  ", "\n", "two\nlines"] as [String?] {
            #expect(WindowDeckBadge(empty) == nil)
        }
        for dot in ["•", "●", "·", "🔴"] {
            #expect(WindowDeckBadge(dot) == .dot)
            #expect(WindowDeckBadge(dot)?.caption == nil)
            #expect(WindowDeckBadge(dot)?.accessibilityLabel == "Notification dot")
        }
        #expect(WindowDeckBadge(" 12 ") == .count("12"))
        #expect(WindowDeckBadge("12")?.caption == "12")
        #expect(WindowDeckBadge("99+") == .text("99+"))
        #expect(WindowDeckBadge("NEW")?.caption == "NEW")
        #expect(WindowDeckBadge("12345")?.caption == "9999+")
        #expect(WindowDeckBadge("12345")?.accessibilityLabel == "Dock badge 12345")
        #expect(WindowDeckBadge("Paused")?.caption == "Pau…")
        #expect(WindowDeckBadge("Paused")?.accessibilityLabel == "Dock badge Paused")
    }

    @Test func matchesApplicationURLsAndChecksBothProcessAndBundle() {
        let other = URL(fileURLWithPath: "/Applications/Other/Example.app")
        let apps: [WindowDeckBadges.Application] = [
            .init(pid: 8, bundleID: "one", url: appURL),
            .init(pid: 9, bundleID: "one", url: other),
            .init(pid: 10, bundleID: "two", url: appURL.appendingPathComponent("Contents")),
        ]
        let items: [WindowDeckBadges.Item] = [
            .init(url: URL(fileURLWithPath: "/Applications/Example.app"), badge: .count("7")),
        ]
        let labels = WindowDeckBadges(applications: apps, items: items)
        #expect(labels[8, "one"] == .count("7"))
        #expect(labels[8, "two"] == nil)
        #expect(labels[9, "one"] == nil)
        #expect(labels[10, "two"] == nil)
        #expect(WindowDeckBadges(applications: [], items: items)[8, "one"] == nil)
    }

    @MainActor @Test func clearingOrChangingBadgesLeavesTheSelectionAlone() {
        let apps: [WindowDeckBadges.Application] = [.init(pid: 8, bundleID: "one", url: appURL)]
        let entries = [1, 2].map {
            WindowDeckEntry(id: "w\($0)", title: "Test", applicationName: "Example", bundleID: "one", pid: 8,
                            workspace: "Z", group: nil, displayName: "Display", isApp: false,
                            isFocused: $0 == 1, isParked: false)
        }
        let model = WindowDeckModel(isRail: false, displayName: "Display", entries: entries, selection: "w2")
        for value in [WindowDeckBadge.dot, .count("3"), nil] {
            let items = value.map { [WindowDeckBadges.Item(url: appURL, badge: $0)] } ?? []
            model.badges = WindowDeckBadges(applications: apps, items: items)
            for entry in entries { #expect(model.badges[entry.pid, entry.bundleID] == value) }
            #expect(model.entries == entries && model.selection == "w2")
        }
        #expect(model.badges == WindowDeckBadges())
    }
}
