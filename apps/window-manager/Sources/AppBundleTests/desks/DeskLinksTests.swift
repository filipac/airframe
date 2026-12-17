@testable import AppBundle
import Testing

@Suite
struct DeskLinksTests {
    private typealias Display = NativeSpaceInventory.Display
    private typealias Space = NativeSpaceInventory.Space

    private let home = Space(id: 10, uuid: nil, type: 0)
    private let work = Space(id: 11, uuid: "work", type: 0)
    private let extra = Space(id: 12, uuid: "extra", type: 0)
    private let fullscreen = Space(id: 19, uuid: "movie", type: 4)
    private let secondary = Display(
        id: "B", name: "External", isMain: false, current: 21,
        spaces: [.init(id: 21, uuid: "work", type: 0)],
    )

    private func primary(_ current: UInt64, _ spaces: [Space]) -> Display {
        .init(id: "A", name: "Built-in", isMain: true, current: current, spaces: spaces)
    }

    private func routes(
        _ screens: [Display], separate: Bool = true, display: String = "main",
        names: [String] = ["Home", "Work"], saved: [String: String] = [:],
    ) -> DeskLinks? {
        DeskLinks(
            config: DesksConfig(enabled: true, names: names, display: display),
            inventory: .init(separateDisplays: separate, displays: screens),
            stored: saved,
        )
    }

    @Test func primaryDisplayUsesIdentityAndPrioritizesOriginalDesktop() throws {
        let main = primary(11, [work, fullscreen, home])
        let result = try #require(routes([secondary, main]))
        #expect(result.display == main)
        #expect(result.separate)
        #expect(result.ordinary == [work, home])
        #expect(result.links == [10: "Home", 11: "Work"])
        #expect(result.nativeVisible == [11, 21])
        #expect(result.isOrdinary && result.current == "Work")
    }

    @Test func namedDisplayMustBeUniqueAndUnifiedDesktopsUseOneDriver() throws {
        let main = primary(10, [home, work])
        let named = try #require(routes([main, secondary], display: "External"))
        #expect(named.display == secondary)
        #expect(named.current == "Home")
        #expect(named.nativeVisible == [10, 21])
        let other = Display(id: "C", name: "External", isMain: false, current: 31, spaces: [.init(id: 31, uuid: nil, type: 0)])
        #expect(routes([main, secondary, other], display: "External") == nil)
        #expect(routes([main, secondary], display: "Unknown") == nil)
        #expect(routes([secondary]) == nil)
        let unified = try #require(routes([main], separate: false, display: "External"))
        #expect(!unified.separate && unified.current == "Home")
        #expect(unified.nativeVisible == [10])
        #expect(routes([main, secondary], separate: false) == nil)
    }

    @Test func stableBindingsSurviveReorderingAndNativeIDChanges() throws {
        let main = primary(11, [home, work, extra])
        #expect(DeskLinks.key(home, main) == "A:native-10")
        #expect(DeskLinks.key(.init(id: 10, uuid: "", type: 0), main) == "A:native-10")
        #expect(DeskLinks.key(work, main) != DeskLinks.key(work, secondary))
        let saved = [
            DeskLinks.key(work, main): "Studio", DeskLinks.key(extra, main): "Work",
            DeskLinks.key(work, secondary): "Home",
        ]
        let reopened = Space(id: 90, uuid: work.uuid, type: 0)
        let reordered = primary(90, [extra, reopened, home])
        let result = try #require(routes([reordered, secondary], names: ["Home", "Work", "Studio"], saved: saved))
        #expect(result.links == [10: "Home", 12: "Work", 90: "Studio"])
        #expect(result.current == "Studio")
    }

    @Test func staleOrConflictingBindingsCannotDuplicateDeskNames() throws {
        let main = primary(12, [home, work, extra])
        let saved = ["A:native-10": "Removed", "A:work": "Work", "A:extra": "Work"]
        let result = try #require(routes([main], saved: saved))
        #expect(result.links == [10: "Home", 11: "Work"])
        #expect(result.isOrdinary && result.current == nil)
        #expect(result.nativeVisible == [12])
    }

    @Test func rebindingSwapsBothSidesAndPreservesUnrelatedDisplays() throws {
        let main = primary(11, [home, work, extra, fullscreen])
        let names = ["Home", "Work", "Studio"]
        let stored = ["B:work": "Studio", "A:movie": "Unrelated"]
        let old = try #require(routes([main, secondary], names: names, saved: stored))
        let updated = try #require(old.rebindingCurrent(to: "Home", stored: stored))
        #expect(updated["B:work"] == "Studio" && updated["A:movie"] == "Unrelated")
        let next = try #require(routes([main, secondary], names: names, saved: updated))
        #expect(next.current == "Home")
        #expect(next.links == [10: "Work", 11: "Home", 12: "Studio"])
        #expect(next.rebindingCurrent(to: "Home", stored: updated) == updated)
        #expect(next.rebindingCurrent(to: "Unknown", stored: updated) == nil)
    }

    @Test func bindingPreviouslyUnlinkedDesktopReleasesItsDonor() throws {
        let main = primary(12, [home, work, extra])
        let saved = ["A:native-10": "Home", "A:work": "Work", "B:work": "Home"]
        let old = try #require(routes([main], saved: saved))
        #expect(old.current == nil)
        let updated = try #require(old.rebindingCurrent(to: "Work", stored: saved))
        #expect(updated["A:work"] == nil)
        #expect(updated["B:work"] == "Home")
        let next = try #require(routes([main], saved: updated))
        #expect(next.current == "Work" && next.links == [10: "Home", 12: "Work"])
    }

    @Test func unsupportedSpacesCannotBeLinkedOrCountedAsVisibleDesktops() throws {
        for unavailable in [fullscreen, Space(id: 99, uuid: "special", type: 8)] {
            let main = primary(unavailable.id, [home, unavailable, work])
            let result = try #require(routes([main, secondary]))
            #expect(!result.isOrdinary && result.current == nil)
            #expect(result.nativeVisible == [21])
            #expect(result.rebindingCurrent(to: "Home", stored: [:]) == nil)
        }
    }

    @Test func transferRequiresAUniqueChangeBetweenLinkedOrdinaryDesktops() throws {
        let main = primary(10, [home, work, extra, fullscreen])
        let links = try #require(routes([main, secondary]))
        #expect(links.destination(before: [10], after: [11]) == "Work")
        #expect(links.destination(before: [11], after: [10]) == "Home")
        let invalid: [Set<UInt64>?] = [nil, [], [10], [10, 11], [11, 21], [12], [19], [21], [900]]
        for value in invalid {
            #expect(links.destination(before: [10], after: value) == nil)
            #expect(links.destination(before: value, after: [10]) == nil)
        }
    }
}
