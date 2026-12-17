@testable import AppBundle
import CoreGraphics
import Testing

struct WindowDeckViewTest {
    @Test func keyboardColumnsMatchThePanelWidths() {
        for width in [640, 879, 880, 1280, 2560] {
            let display = CGSize(width: width, height: 900)
            for count in [1, 6, 7, 8, 29] {
                let size = WindowDeckView.preferredSize(rail: false, entries: count, available: display)
                let columns = WindowDeckView.columnCount(rail: false, entries: count, available: display)
                #expect(columns == (width >= 880 && count >= 7 ? 2 : 1))
                #expect((size.width > 800) == (columns == 2))
                #expect(size.width <= display.width - 44)
            }
        }
        let wide = CGSize(width: 1440, height: 900)
        let odd = WindowDeckView.preferredSize(rail: false, entries: 7, available: wide)
        let even = WindowDeckView.preferredSize(rail: false, entries: 8, available: wide)
        #expect(odd == even)
    }

    @Test func decksFitEachDisplayAndScrollOnlyWhenNeeded() {
        for rail in [true, false] {
            let narrow = CGSize(width: 340, height: 405)
            let one = WindowDeckView.preferredSize(rail: rail, entries: 1, available: narrow)
            let many = WindowDeckView.preferredSize(rail: rail, entries: 100, available: narrow)
            #expect(one.height < many.height)
            #expect(many.width <= narrow.width - 44)
            #expect(many.height <= narrow.height - 44)
            #expect(many == WindowDeckView.preferredSize(rail: rail, entries: 300, available: narrow))
        }
        let wide = CGSize(width: 2560, height: 1440)
        #expect(WindowDeckView.columnCount(rail: true, entries: 100, available: wide) == 1)
        let empty = WindowDeckView.preferredSize(rail: true, entries: 0, available: wide)
        #expect(empty.height > 0 && empty.width > 0)
    }
}

@MainActor
struct WindowDeckHintsTest {
    @Test func releaseInstructionsFollowTheConfiguredTriggerInEitherLayout() {
        for rail in [true, false] {
            let legacy = WindowDeckModel(isRail: rail, displayName: "Studio", entries: [])
            #expect(legacy.releaseHint == "Select, then release ⌥")
            #expect(!legacy.accessibleHint.contains("Command"))
            let combo = WindowDeckModel(isRail: rail, displayName: "Studio", trigger: .optionCommand, entries: [])
            #expect(combo.releaseKeys == "⌥ or ⌘")
            #expect(combo.accessibleHint.contains("either Option or Command"))
            #expect(combo.accessibleHint.contains("cancel"))
            let all = WindowDeckModel(isRail: rail, displayName: "Studio", trigger: .controlOption, entries: [])
            #expect(all.releaseKeys == "⌃ or ⌥")
            #expect(all.accessibleHint.contains("either Control or Option"))
        }
    }
}
