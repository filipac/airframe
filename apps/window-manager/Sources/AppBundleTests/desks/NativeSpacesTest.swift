@testable import AppBundle
import Foundation
import Testing

@MainActor
@Suite
struct NativeSpacesTest {
    private let main = NativeSpaces.Screen(id: "A", name: "Built-in", isMain: true)
    private let external = NativeSpaces.Screen(id: "B", name: "External", isMain: false)

    private func row(_ id: String, current: UInt64 = 1, spaces: [[String: Any]]? = nil) -> [String: Any] {
        [
            "Display Identifier": id,
            "Current Space": ["id64": NSNumber(value: current)],
            "Spaces": spaces ?? [["ManagedSpaceID": NSNumber(value: current), "type": 0, "uuid": ""]],
        ]
    }

    @Test func matchesScreensByIDAndPreservesDesktopOrderAndFullscreen() throws {
        let screens = [
            main, external,
            NativeSpaces.Screen(id: "C", name: "External", isMain: false),
            NativeSpaces.Screen(id: "D", name: "Portrait", isMain: false),
        ]
        let fullScreenID: UInt64 = (1 << 54) + 1
        let rows = [
            row("a"),
            row("B", current: fullScreenID, spaces: [
                ["ManagedSpaceID": 3, "id64": 3, "uuid": "desktop", "type": 0],
                ["ManagedSpaceID": fullScreenID, "uuid": "fullscreen", "type": 4],
                ["id64": 2, "type": 73],
            ]),
            row("D", current: 5),
            row("C", current: 4),
        ]
        let result = try #require(NativeSpaces.parseInventory(rows: rows, screens: screens, separateDisplays: true))
        #expect(result.separateDisplays)
        #expect(result.displays.map(\.id) == ["A", "B", "C", "D"])
        #expect(result.displays.map(\.name) == ["Built-in", "External", "External", "Portrait"])
        #expect(result.displays.map(\.isMain) == [true, false, false, false])
        #expect(result.displays.map(\.current) == [1, fullScreenID, 4, 5])
        #expect(result.displays[0].spaces[0].uuid == nil)
        #expect(result.displays[1].spaces == [
            .init(id: 3, uuid: "desktop", type: 0),
            .init(id: fullScreenID, uuid: "fullscreen", type: 4),
            .init(id: 2, uuid: nil, type: 73),
        ])
        let encoded = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(NativeSpaceInventory.self, from: encoded) == result)
    }

    @Test func unifiedDisplaysRepresentOneSharedDesktop() throws {
        for marker in ["Main", "", main.id] {
            let result = try #require(NativeSpaces.parseInventory(
                rows: [row(marker)], screens: [external, main], separateDisplays: false,
            ))
            #expect(!result.separateDisplays)
            #expect(result.displays == [
                .init(id: "Main", name: main.name, isMain: true, current: 1, spaces: [.init(id: 1, uuid: nil, type: 0)]),
            ])
        }
        #expect(NativeSpaces.parseInventory(rows: [row("B")], screens: [external, main], separateDisplays: false) == nil)
        #expect(NativeSpaces.parseInventory(rows: [row("A"), row("B")], screens: [main, external], separateDisplays: false) == nil)
        let single = NativeSpaces.parseInventory(rows: [row("Main")], screens: [main], separateDisplays: true)
        #expect(single?.displays.first?.id == main.id)
    }

    @Test func rejectsUnmatchedOrAmbiguousDisplaysDuringReconfiguration() {
        let rows = [row("A"), row("B", current: 2)]
        for screens in [
            [], [main], [external, external], [main, main],
            [main, .init(id: "a", name: "Duplicate", isMain: false)],
            [main, .init(id: "B", name: "Other", isMain: true)],
        ] {
            #expect(NativeSpaces.parseInventory(rows: rows, screens: screens, separateDisplays: true) == nil)
        }
        for marker in ["", "Main", "unknown", "a"] {
            #expect(NativeSpaces.parseInventory(
                rows: [row("A"), row(marker, current: 2)], screens: [main, external], separateDisplays: true,
            ) == nil)
        }
    }

    @Test func rejectsDuplicateDesktopIDsAndMissingCurrentSpace() {
        let duplicate = row("A", spaces: [["id64": 1, "type": 0], ["ManagedSpaceID": 1, "type": 4]])
        #expect(NativeSpaces.parseInventory(rows: [duplicate], screens: [main], separateDisplays: true) == nil)
        #expect(NativeSpaces.parseInventory(rows: [row("A"), row("B")], screens: [main, external], separateDisplays: true) == nil)
        let missing = row("A", current: 7, spaces: [["id64": 1, "type": 0]])
        #expect(NativeSpaces.parseInventory(rows: [missing], screens: [main], separateDisplays: true) == nil)
        var transition = row("A")
        transition["Current Space"] = ["ManagedSpaceID": 1, "type": 4]
        #expect(NativeSpaces.parseInventory(rows: [transition], screens: [main], separateDisplays: true) == nil)
        transition["Current Space"] = ["id64": 1, "uuid": "previous"]
        transition["Spaces"] = [["id64": 1, "type": 0, "uuid": "replacement"]]
        #expect(NativeSpaces.parseInventory(rows: [transition], screens: [main], separateDisplays: true) == nil)
    }

    @Test func rejectsIncompleteOrInconsistentMetadata() {
        for key in ["Current Space", "Display Identifier", "Spaces"] {
            var missing = row("A")
            missing.removeValue(forKey: key)
            #expect(NativeSpaces.parseInventory(rows: [missing], screens: [main], separateDisplays: true) == nil)
        }
        let badRows: [[String: Any]] = [
            [:], ["type": 0], ["id64": 1],
            ["ManagedSpaceID": 1, "id64": 9, "type": 0],
            ["ManagedSpaceID": 1, "type": -1],
            ["ManagedSpaceID": 1, "type": true],
            ["ManagedSpaceID": 1, "type": 0, "uuid": 4],
        ]
        for space in badRows {
            let rows = [row("A", spaces: [space])]
            #expect(NativeSpaces.parseInventory(rows: rows, screens: [main], separateDisplays: true) == nil)
        }
    }

    @Test func membershipRetainsAllSpacesAndRejectsPartialResults() {
        let values: [Any] = [1, NSNumber(value: UInt64.max), 1]
        #expect(NativeSpaces.parseMembership(values) == Set([1, UInt64.max]))
        #expect(NativeSpaces.spaces(for: 0) == nil)
        #expect(NativeSpaces.parseMembership([]) == nil)
        let invalid: [Any] = [0, -1, true, false, "9", 1.75, NSNull()]
        for value in invalid {
            #expect(NativeSpaces.parseMembership([1, value]) == nil)
            let rows = [row("A", spaces: [["ManagedSpaceID": value, "type": 0]])]
            #expect(NativeSpaces.parseInventory(rows: rows, screens: [main], separateDisplays: true) == nil)
        }
    }
}
