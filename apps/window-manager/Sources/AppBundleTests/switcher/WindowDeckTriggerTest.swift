@testable import AppBundle
import AppKit
import Testing

struct WindowDeckTriggerTest {
    @Test func bothHoldsPresentAtThePointerAcrossStackedAndOffsetDisplays() {
        let screens = [
            CGRect(x: 0, y: 0, width: 3840, height: 2160),
            CGRect(x: 3840, y: 459, width: 2056, height: 1329),
            CGRect(x: 1018, y: -1080, width: 1920, height: 1080),
            CGRect(x: -1920, y: 316, width: 1920, height: 1080),
        ]
        for fallback in [-1, 0, 1, 2, 3] {
            for (index, frame) in screens.enumerated() {
                let point = CGPoint(x: frame.midX, y: frame.midY)
                #expect(WindowDeckPointer.screenIndex(at: point, in: screens, fallback: fallback) == index)
            }
        }
        #expect(WindowDeckPointer.screenIndex(at: CGPoint(x: 3840, y: 700), in: screens, fallback: 0) == 1)
        #expect(WindowDeckPointer.screenIndex(at: CGPoint(x: 1200, y: 0), in: screens, fallback: 0) == 2)
        #expect(WindowDeckPointer.screenIndex(at: CGPoint(x: 1, y: 2160), in: screens, fallback: 1) == 0)
        let gap = CGPoint(x: -50, y: -20)
        #expect(WindowDeckPointer.screenIndex(at: gap, in: screens, fallback: 2) == 2)
        #expect(WindowDeckPointer.screenIndex(at: gap, in: screens, fallback: 8) == nil)
        #expect(WindowDeckPointer.screenIndex(at: gap, in: [], fallback: 0) == nil)
    }

    @MainActor
    @Test func currentDeskCanBeThePrimaryScopeInBothFormats() {
        let json = parseConfig("{switcher:{scope:'desk'}}", json5: true)
        let toml = parseConfig("[switcher]\nscope = 'desk'")
        #expect(json.errors.isEmpty && toml.errors.isEmpty)
        #expect(json.config.switcher.scope == .desk)
        #expect(json.config.switcher == toml.config.switcher)
        let previous = parseConfig("{}", json5: true)
        #expect(ConfigChanges.describe(from: previous.config, to: json.config) == ["Window Deck · Current workspace → Current desk"])
        #expect(!parseConfig("{switcher:{scope:'desks'}}", json5: true).errors.isEmpty)
    }

    private func revealed() -> WindowDeckTrigger {
        var hold = WindowDeckTrigger()
        #expect(hold.flagsChanged(.option, keyCode: 58, mouseButtons: 0) == .arm(1))
        #expect(hold.timeout(1, stillAlone: true) == .show)
        return hold
    }

    @Test func eitherOptionKeyRevealsAndBareReleaseAlwaysCancels() {
        for key: UInt16 in [58, 61] {
            var hold = WindowDeckTrigger()
            #expect(hold.flagsChanged([.option, .capsLock], keyCode: key, mouseButtons: 0) == .arm(1))
            #expect(hold.isWaiting && !hold.isVisible)
            #expect(hold.timeout(1, stillAlone: true) == .show)
            #expect(hold.isVisible)
            #expect(hold.flagsChanged(.capsLock, keyCode: key, mouseButtons: 0) == .dismiss)
            #expect(hold.phase == .idle)
        }
    }

    @Test func earlyReleaseAndLateTimersCannotRevealANewerGesture() {
        var hold = WindowDeckTrigger()
        #expect(hold.flagsChanged(.option, keyCode: 58, mouseButtons: 0) == .arm(1))
        #expect(hold.flagsChanged([], keyCode: 58, mouseButtons: 0) == .cancelDelay)
        #expect(hold.flagsChanged(.option, keyCode: 61, mouseButtons: 0) == .arm(2))
        #expect(hold.timeout(1, stillAlone: true) == .none)
        #expect(hold.phase == .waiting(2))
        #expect(hold.timeout(2, stillAlone: false) == .cancelDelay)
        #expect(hold.timeout(2, stillAlone: true) == .none)
        #expect(!hold.isVisible)
    }

    @Test func keyOrPointerInterruptionsConsumeTheHoldUntilOptionIsReleased() {
        var hold = WindowDeckTrigger()
        #expect(hold.flagsChanged(.option, keyCode: 58, mouseButtons: 0) == .arm(1))
        #expect(hold.interrupt() == .cancelDelay)
        #expect(hold.confirm() == .none)
        #expect(hold.flagsChanged(.option, keyCode: 58, mouseButtons: 0) == .none)
        #expect(hold.timeout(1, stillAlone: true) == .none)
        #expect(hold.phase == .suppressed)
        #expect(hold.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
        #expect(hold.flagsChanged(.option, keyCode: 58, mouseButtons: 0) == .arm(2))
    }

    @Test func optionMustStartAloneAndRemainAlone() {
        for extra: NSEvent.ModifierFlags in [.shift, .command, .control, .function, .help] {
            var hold = WindowDeckTrigger()
            #expect(hold.flagsChanged([.option, extra], keyCode: 58, mouseButtons: 0) == .none)
            #expect(hold.flagsChanged(.option, keyCode: 56, mouseButtons: 0) == .none)
            #expect(hold.phase == .suppressed)
            _ = hold.flagsChanged([], keyCode: 58, mouseButtons: 0)
            #expect(hold.flagsChanged(.option, keyCode: 58, mouseButtons: 0) == .arm(1))
            #expect(hold.flagsChanged([.option, extra], keyCode: 56, mouseButtons: 0) == .cancelDelay)
            #expect(hold.timeout(1, stillAlone: true) == .none)
        }
        var hold = WindowDeckTrigger()
        #expect(hold.flagsChanged(.option, keyCode: 61, mouseButtons: 1) == .none)
        #expect(!hold.isWaiting)
    }

    @Test func releaseChoosesOnlyAfterIntentionalNavigationAndOnlyOnce() {
        var hold = revealed()
        hold.navigated(true)
        #expect(hold.flagsChanged([], keyCode: 58, mouseButtons: 0) == .choose)
        #expect(hold.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
        #expect(hold.confirm() == .none)
        var explicit = revealed()
        #expect(explicit.confirm() == .choose)
        #expect(explicit.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
    }

    @Test func removingTheSelectionOrClickingAwayPreventsAccidentalCommit() {
        var hold = revealed()
        hold.navigated(true)
        hold.navigated(false)
        #expect(hold.flagsChanged([], keyCode: 58, mouseButtons: 0) == .dismiss)
        var outside = revealed()
        outside.navigated(true)
        #expect(outside.interrupt() == .dismiss)
        #expect(outside.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
        var drag = revealed()
        drag.navigated(true)
        #expect(drag.flagsChanged([], keyCode: 58, mouseButtons: 1) == .dismiss)
    }

    @Test func backwardsTraversalAllowsShiftOnlyAfterReveal() {
        var hold = revealed()
        #expect(hold.flagsChanged([.option, .shift], keyCode: 56, mouseButtons: 0) == .none)
        #expect(hold.isVisible)
        #expect(WindowDeckKey(keyCode: 48, modifiers: [.option, .shift]) == .previous)
        hold.navigated(true)
        #expect(hold.flagsChanged(.shift, keyCode: 58, mouseButtons: 0) == .choose)
        var interrupted = revealed()
        #expect(interrupted.flagsChanged([.option, .command], keyCode: 55, mouseButtons: 0) == .dismiss)
    }

    @Test func optionShortcutsAreNeverConsumedWhileTheGestureIsPending() {
        // Return, Tab, H, J, K and L are common existing Option bindings.
        for code: UInt32 in [36, 48, 4, 38, 40, 37] {
            var hold = WindowDeckTrigger()
            let idle = hold.keyDown(keyCode: code, modifiers: .option)
            #expect(!idle.handled && idle.effect == .none)
            #expect(hold.flagsChanged(.option, keyCode: 58, mouseButtons: 0) == .arm(1))
            let chord = hold.keyDown(keyCode: code, modifiers: .option)
            #expect(!chord.handled && chord.effect == .cancelDelay)
            #expect(hold.timeout(1, stillAlone: true) == .none)
            #expect(hold.phase == .suppressed)
            #expect(hold.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
        }
    }

    @Test func visibleDeckReservesNavigationAndPassesThroughOtherShortcuts() {
        var hold = revealed()
        let next = hold.keyDown(keyCode: 48, modifiers: .option)
        let previous = hold.keyDown(keyCode: 48, modifiers: [.option, .shift])
        #expect(next.handled && next.effect == .move(.next))
        #expect(previous.handled && previous.effect == .move(.previous))
        let escape = hold.keyDown(keyCode: 53, modifiers: .option)
        #expect(escape.handled && escape.effect == .dismiss)
        var explicit = revealed()
        let enter = explicit.keyDown(keyCode: 36, modifiers: .option)
        #expect(enter.handled && enter.effect == .choose)
        var other = revealed()
        other.navigated(true)
        let shortcut = other.keyDown(keyCode: 4, modifiers: .option)
        #expect(!shortcut.handled && shortcut.effect == .dismiss)
        #expect(other.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
    }

    @Test func onlyNavigationKeyCodesAreRecognized() {
        let known: [UInt32: WindowDeckKey] = [
            0: .toggleScope, 48: .next, 123: .left, 124: .right, 125: .down, 126: .up,
            18: .setScope(.workspace), 19: .setScope(.desk), 20: .setScope(.all),
            83: .setScope(.workspace), 84: .setScope(.desk), 85: .setScope(.all),
            36: .confirm, 76: .confirm, 53: .escape,
        ]
        for code: UInt32 in 0...127 {
            #expect(WindowDeckKey(keyCode: code, modifiers: .option) == known[code])
            #expect(WindowDeckKey(keyCode: code, modifiers: [.option, .control]) == nil)
        }
    }

    @Test func scopeShortcutsAreLocalToRevealedDeckAndAlwaysResetNavigation() {
        for mode: WindowDeckConfig.Trigger in [.option, .optionCommand, .controlOption] {
            let keys: [(UInt32, WindowDeckConfig.Scope)] = [
                (18, .workspace), (19, .desk), (20, .all),
                (83, .workspace), (84, .desk), (85, .all),
            ]
            for (key, scope) in keys {
                var hold = WindowDeckTrigger(mode: mode)
                let chord = mode.modifiers
                let eventFlags = key >= 83 ? chord.union(.numericPad) : chord
                #expect(!hold.keyDown(keyCode: key, modifiers: eventFlags).handled)
                #expect(hold.flagsChanged(chord, keyCode: 58, mouseButtons: 0) == .arm(1))
                let pending = hold.keyDown(keyCode: key, modifiers: eventFlags)
                #expect(!pending.handled && pending.effect == .cancelDelay)
                #expect(hold.timeout(1, stillAlone: true) == .none)
                #expect(hold.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
                #expect(hold.flagsChanged(chord, keyCode: 58, mouseButtons: 0) == .arm(2))
                #expect(hold.timeout(2, stillAlone: true) == .show)
                let review = hold.keyDown(keyCode: key, modifiers: eventFlags, allowSelection: false)
                #expect(review.handled && review.effect == .none)
                hold.navigated(true)
                let revealed = hold.keyDown(keyCode: key, modifiers: eventFlags)
                #expect(revealed.handled && revealed.effect == .setScope(scope))
                #expect(hold.flagsChanged(chord.subtracting(.option), keyCode: 58, mouseButtons: 0) == .dismiss)
            }
        }
    }

    @Test func stationaryPointerAndOtherDisplaysCannotNavigate() {
        let frame = CGRect(x: -500, y: 120, width: 400, height: 900)
        var pointer = WindowDeckPointer(anchor: CGPoint(x: -300, y: 200))
        #expect(pointer.moved(to: CGPoint(x: -300, y: 200), in: frame) == false)
        #expect(pointer.moved(to: CGPoint(x: -299, y: 201), in: frame) == false)
        #expect(pointer.moved(to: CGPoint(x: 0, y: 200), in: frame) == false)
        #expect(pointer.moved(to: CGPoint(x: -280, y: 200), in: frame) == true)
        #expect(pointer.moved(to: CGPoint(x: -280, y: 200), in: frame) == false)
    }

    @Test func centeredAndRightPlacementRespectEachDisplaysVisibleFrame() {
        for display in [CGRect(x: -1728, y: -200, width: 1728, height: 1070), CGRect(x: 80, y: 52, width: 990, height: 800)] {
            let size = CGSize(width: 350, height: 560)
            let center = WindowDeckPanel.placement(size: size, within: display, rail: false)
            let rail = WindowDeckPanel.placement(size: size, within: display, rail: true)
            #expect(display.contains(center))
            #expect(display.contains(rail))
            #expect(center.midX == display.midX && center.midY == display.midY)
            #expect(rail.maxX == display.maxX - 18 && rail.midY == display.midY)
        }
    }
}

struct WindowDeckAllWindowsHoldTest {
    private let settings = WindowDeckConfig(trigger: .optionCommand, allWindowsTrigger: .controlOption, holdMS: 300)
    private let all: NSEvent.ModifierFlags = [.control, .option]

    @Test func eitherSideAndOrderUseTheRightScopePerHold() {
        for option: UInt16 in [58, 61] {
            for control: UInt16 in [59, 62] {
                for first in [option, control] {
                    var hold = WindowDeckTrigger(settings: settings)
                    #expect(hold.observedModifiers == [.control, .option, .command])
                    let initial: NSEvent.ModifierFlags = first == option ? .option : .control
                    let second = first == control ? option : control
                    #expect(hold.flagsChanged(initial, keyCode: first, mouseButtons: 0) == .none)
                    #expect(hold.phase == .partial)
                    #expect(hold.flagsChanged(all, keyCode: second, mouseButtons: 0) == .arm(1))
                    #expect(hold.timeout(1, stillAlone: true) == .show)
                    #expect(hold.mode == .controlOption && hold.initialScope == .all)
                    #expect(hold.keyDown(keyCode: 48, modifiers: all.union(.shift)).effect == .move(.previous))
                    #expect(hold.keyDown(keyCode: 125, modifiers: all.union([.numericPad, .function])).effect == .move(.down))
                    hold.navigated(true)
                    #expect(hold.flagsChanged(initial, keyCode: second, mouseButtons: 0) == .choose)
                    #expect(hold.flagsChanged([], keyCode: first, mouseButtons: 0) == .none)
                    #expect(hold.flagsChanged(.option, keyCode: option, mouseButtons: 0) == .none)
                    #expect(hold.flagsChanged([.option, .command], keyCode: 55, mouseButtons: 0) == .arm(2))
                    #expect(hold.timeout(2, stillAlone: true) == .show)
                    #expect(hold.mode == .optionCommand && hold.initialScope == .workspace)
                    #expect(hold.flagsChanged(.command, keyCode: option, mouseButtons: 0) == .dismiss)
                }
            }
        }
    }

    @Test func configuredPrimaryDeskScopeLeavesSecondShortcutOnAll() {
        var configured = settings
        configured.scope = .desk
        var hold = WindowDeckTrigger(settings: configured)
        #expect(hold.initialScope == .desk)
        #expect(hold.flagsChanged(all, keyCode: 59, mouseButtons: 0) == .arm(1))
        #expect(hold.initialScope == .all)
        #expect(hold.flagsChanged([], keyCode: 59, mouseButtons: 0) == .cancelDelay)
        #expect(hold.flagsChanged([.option, .command], keyCode: 55, mouseButtons: 0) == .arm(2))
        #expect(hold.initialScope == .desk)
    }

    @Test func existingBindingsAndCancelledHoldsKeepTheirKeys() {
        for key: UInt32 in [49, 42] { // Ctrl-Option-Space and Ctrl-Option-Backslash
            var hold = WindowDeckTrigger(settings: settings)
            #expect(hold.flagsChanged(all, keyCode: 59, mouseButtons: 0) == .arm(1))
            let binding = hold.keyDown(keyCode: key, modifiers: all)
            #expect(binding.effect == .cancelDelay && !binding.handled)
            #expect(hold.timeout(1, stillAlone: true) == .none)
            #expect(hold.flagsChanged(.option, keyCode: 59, mouseButtons: 0) == .none)
            #expect(hold.flagsChanged([.option, .command], keyCode: 55, mouseButtons: 0) == .none)
            #expect(hold.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
            #expect(hold.phase == .idle)
        }
    }

    @Test func noCrossActivationWhileThreeModifiersOrDragAreHeld() {
        var hold = WindowDeckTrigger(settings: settings)
        #expect(hold.flagsChanged(all, keyCode: 59, mouseButtons: 0) == .arm(1))
        #expect(hold.flagsChanged(all.union(.command), keyCode: 55, mouseButtons: 0) == .cancelDelay)
        #expect(hold.flagsChanged([.option, .command], keyCode: 59, mouseButtons: 0) == .none)
        #expect(hold.timeout(1, stillAlone: true) == .none)
        #expect(hold.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
        #expect(hold.flagsChanged(all, keyCode: 59, mouseButtons: 1) == .none)
        #expect(!hold.isWaiting)
    }

    @Test func togglingScopeAndEscapeDoNotCommitASelection() {
        var hold = WindowDeckTrigger(settings: settings)
        #expect(hold.flagsChanged(all, keyCode: 58, mouseButtons: 0) == .arm(1))
        #expect(hold.timeout(1, stillAlone: true) == .show)
        hold.navigated(true)
        #expect(hold.keyDown(keyCode: 0, modifiers: all).effect == .toggleScope)
        #expect(hold.flagsChanged(.control, keyCode: 58, mouseButtons: 0) == .dismiss)
        #expect(hold.flagsChanged([], keyCode: 59, mouseButtons: 0) == .none)
        #expect(hold.flagsChanged(all, keyCode: 58, mouseButtons: 0) == .arm(2))
        #expect(hold.timeout(2, stillAlone: true) == .show)
        #expect(hold.keyDown(keyCode: 53, modifiers: all).effect == .dismiss)
    }

    @Test func legacyOptionDelayCanBeReplacedByALongerChord() {
        var hold = WindowDeckTrigger(settings: WindowDeckConfig(allWindowsTrigger: .controlOption))
        #expect(hold.flagsChanged(.option, keyCode: 58, mouseButtons: 0) == .arm(1))
        #expect(hold.flagsChanged(all, keyCode: 59, mouseButtons: 0) == .arm(2))
        #expect(hold.timeout(1, stillAlone: true) == .none)
        #expect(hold.timeout(2, stillAlone: true) == .show)
        #expect(hold.initialScope == .all)
        #expect(hold.flagsChanged(.option, keyCode: 59, mouseButtons: 0) == .dismiss)
    }
}

struct WindowDeckChordTest {
    private let chord: NSEvent.ModifierFlags = [.option, .command]

    private func revealed() -> WindowDeckTrigger {
        var hold = WindowDeckTrigger(mode: .optionCommand)
        #expect(hold.flagsChanged(.command, keyCode: 55, mouseButtons: 0) == .none)
        #expect(hold.flagsChanged(chord, keyCode: 58, mouseButtons: 0) == .arm(1))
        #expect(hold.timeout(1, stillAlone: true) == .show)
        return hold
    }

    @Test func scopeKeyOnlyWorksWhileRevealedAndClearsPriorNavigation() {
        var hold = revealed()
        hold.navigated(true)
        let toggle = hold.keyDown(keyCode: 0, modifiers: chord)
        #expect(toggle.handled && toggle.effect == .toggleScope)
        #expect(hold.flagsChanged(.command, keyCode: 58, mouseButtons: 0) == .dismiss)
        var waiting = WindowDeckTrigger(mode: .optionCommand)
        _ = waiting.flagsChanged(chord, keyCode: 58, mouseButtons: 0)
        #expect(!waiting.keyDown(keyCode: 0, modifiers: chord).handled)
        var review = revealed()
        let key = review.keyDown(keyCode: 0, modifiers: chord, allowSelection: false)
        #expect(key.handled && key.effect == .none)
    }

    @Test func eitherOrderAndEitherSideArmOnlyWhenBothKeysAreDown() {
        for option: UInt16 in [58, 61] {
            for command: UInt16 in [55, 54] {
                for first in [option, command] {
                    var hold = WindowDeckTrigger(mode: .optionCommand)
                    let initial: NSEvent.ModifierFlags = first == option ? .option : .command
                    let second = first == option ? command : option
                    #expect(hold.flagsChanged(initial, keyCode: first, mouseButtons: 0) == .none)
                    #expect(hold.phase == .partial)
                    #expect(!hold.isWaiting && !hold.isVisible)
                    #expect(hold.flagsChanged(chord, keyCode: second, mouseButtons: 0) == .arm(1))
                    #expect(hold.timeout(1, stillAlone: true) == .show)
                    #expect(hold.flagsChanged(initial, keyCode: second, mouseButtons: 0) == .dismiss)
                    #expect(hold.flagsChanged([], keyCode: first, mouseButtons: 0) == .none)
                    #expect(hold.phase == .idle)
                }
            }
        }
    }

    @Test func releaseOfEitherModifierCommitsOnlyOnceAfterNavigating() {
        for released: UInt16 in [55, 58] {
            let other: UInt16 = released == 55 ? 58 : 55
            let remaining: NSEvent.ModifierFlags = released == 55 ? .option : .command
            var hold = revealed()
            hold.navigated(true)
            #expect(hold.flagsChanged(remaining, keyCode: released, mouseButtons: 0) == .choose)
            #expect(hold.flagsChanged(chord, keyCode: released, mouseButtons: 0) == .none)
            #expect(hold.flagsChanged(remaining, keyCode: released, mouseButtons: 0) == .none)
            #expect(hold.flagsChanged([], keyCode: other, mouseButtons: 0) == .none)
            #expect(hold.phase == .idle)
        }
    }

    @Test func quickArrowsReachSwapBindingsAndVisibleArrowsNavigate() {
        let keys: [UInt32: WindowDeckKey] = [123: .left, 124: .right, 125: .down, 126: .up]
        for (code, direction) in keys {
            var pending = WindowDeckTrigger(mode: .optionCommand)
            #expect(pending.flagsChanged(.option, keyCode: 58, mouseButtons: 0) == .none)
            #expect(pending.flagsChanged(chord, keyCode: 55, mouseButtons: 0) == .arm(1))
            let fast = pending.keyDown(keyCode: code, modifiers: chord)
            #expect(!fast.handled && fast.effect == .cancelDelay)
            #expect(pending.timeout(1, stillAlone: true) == .none)
            #expect(pending.flagsChanged(.option, keyCode: 55, mouseButtons: 0) == .none)
            #expect(pending.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
            for flags in [chord, chord.union([.numericPad, .function])] {
                var open = revealed()
                let result = open.keyDown(keyCode: code, modifiers: flags)
                #expect(result.handled && result.effect == .move(direction))
                // No selection changed, for example when there is a single row.
                #expect(open.flagsChanged(.command, keyCode: 58, mouseButtons: 0) == .dismiss)
            }
        }
    }

    @Test func existingShortcutsCancelBeforeOrAfterBothModifiers() {
        for code: UInt32 in [36, 48, 4, 38, 40, 37] {
            var partial = WindowDeckTrigger(mode: .optionCommand)
            #expect(partial.flagsChanged(.option, keyCode: 58, mouseButtons: 0) == .none)
            let first = partial.keyDown(keyCode: code, modifiers: .option)
            #expect(!first.handled && first.effect == .none)
            #expect(partial.flagsChanged(chord, keyCode: 55, mouseButtons: 0) == .none)
            #expect(!partial.isWaiting)
        }
        // An unrelated shortcut must not commit an earlier hover or arrow selection.
        var open = revealed()
        open.navigated(true)
        let shortcut = open.keyDown(keyCode: 4, modifiers: chord)
        #expect(!shortcut.handled && shortcut.effect == .dismiss)
        #expect(open.flagsChanged(.option, keyCode: 55, mouseButtons: 0) == .none)
        #expect(open.flagsChanged([], keyCode: 58, mouseButtons: 0) == .none)
    }

    @Test func invalidModifierAndButtonCombinationsNeverArm() {
        let mode = WindowDeckConfig.Trigger.optionCommand
        #expect(mode.matches(chord.union(.capsLock)))
        #expect(!mode.matches(.option))
        #expect(!mode.matches(.command))
        #expect(!WindowDeckConfig.Trigger.option.matches(chord))
        for extra: NSEvent.ModifierFlags in [.shift, .control, .function, .help] {
            var hold = WindowDeckTrigger(mode: mode)
            #expect(!mode.matches(chord.union(extra)))
            #expect(hold.flagsChanged(chord.union(extra), keyCode: 55, mouseButtons: 0) == .none)
            #expect(hold.flagsChanged(chord, keyCode: 56, mouseButtons: 0) == .none)
            #expect(hold.phase == .suppressed)
        }
        var drag = WindowDeckTrigger(mode: mode)
        #expect(drag.flagsChanged(.command, keyCode: 55, mouseButtons: 1) == .none)
        #expect(drag.flagsChanged(chord, keyCode: 58, mouseButtons: 0) == .none)
        #expect(!drag.isWaiting)
    }

    @Test func earlyReleaseAndStaleDeadlinesAreInert() {
        var hold = WindowDeckTrigger(mode: .optionCommand)
        #expect(hold.flagsChanged(.command, keyCode: 55, mouseButtons: 0) == .none)
        #expect(hold.flagsChanged([], keyCode: 55, mouseButtons: 0) == .none)
        #expect(hold.flagsChanged(chord, keyCode: 55, mouseButtons: 0) == .arm(1))
        #expect(hold.flagsChanged(.command, keyCode: 58, mouseButtons: 0) == .cancelDelay)
        #expect(hold.flagsChanged([], keyCode: 55, mouseButtons: 0) == .none)
        #expect(hold.flagsChanged(chord, keyCode: 58, mouseButtons: 0) == .arm(2))
        #expect(hold.timeout(1, stillAlone: true) == .none)
        #expect(hold.timeout(2, stillAlone: false) == .cancelDelay)
        #expect(!hold.isVisible)
    }

    @Test func tabEscapeEnterAndOtherCombinationsRespectTheActiveGesture() {
        var hold = revealed()
        let reverse = hold.keyDown(keyCode: 48, modifiers: chord.union(.shift))
        #expect(reverse.handled && reverse.effect == .move(.previous))
        let escape = hold.keyDown(keyCode: 53, modifiers: chord)
        #expect(escape.handled && escape.effect == .dismiss)
        var explicit = revealed()
        let enter = explicit.keyDown(keyCode: 36, modifiers: chord)
        #expect(enter.handled && enter.effect == .choose)
        for flags in [.option, .command, chord.union(.control), chord.union(.shift)] {
            var other = revealed()
            other.navigated(true)
            let result = other.keyDown(keyCode: 123, modifiers: flags)
            #expect(!result.handled && result.effect == .dismiss)
        }
    }
}
