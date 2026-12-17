@testable import AppBundle
import Testing

@MainActor
struct DesksMenuTest {
    private func menu(display: String? = "Studio Display", count: Int = 2,
                      linked: Bool = false, suspended: Bool = false) -> DesksMenu {
        DesksMenu(state: DeskMenuState(
            active: "Work", names: ["Work", "Home"], display: display,
            desktopCount: count, linked: linked, suspended: suspended,
        ))
    }

    @Test func linkedDeskIsIdentifiedAndOnlyOtherDesksAreSelectable() {
        let linked = menu(linked: true)
        #expect(linked.title == "Desk Work · Native Space")
        #expect(linked.canBind)
        #expect(!linked.canSelect("Work"))
        #expect(linked.canSelect("Home"))
        #expect(!linked.canSelect("Unknown"))
    }

    @Test func nativeBindingNeedsADisplayButManualSwitchingDoesNot() {
        for manual in [menu(display: nil), menu(count: 0)] {
            #expect(manual.title == "Desk Work")
            #expect(!manual.canBind)
            #expect(manual.canSelect("Home"))
        }
    }

    @Test func menuDescribesTheActualPersistencePolicy() {
        #expect(DesksMenu.linkNote(persist: true).contains("across launches"))
        #expect(DesksMenu.linkNote(persist: false).contains("until Airframe quits"))
    }

    @Test func suspendedDesktopsDisableBothActions() {
        let suspended = menu(linked: true, suspended: true)
        #expect(suspended.title == "Desk Work · Paused")
        #expect(!suspended.canBind)
        #expect(!suspended.canSelect("Home"))
    }
}
