import AirframeProtocol
import SwiftUI

/// Airframe includes the result of "desk list" in its atomic desktop snapshot.
/// A selection belongs to that manager instance and revision, even if names are reused.
struct DeskPickerState: Equatable {
    let session: ManagerSession
    let revision: UInt64?
    let desks: DesktopSnapshot.Desks

    init?(_ snapshot: Snapshot) {
        guard let session = snapshot.session, case .airframe = session,
              snapshot.capabilities.contains("desk"), let desks = snapshot.desks,
              desks.names.contains(desks.active), Set(desks.names).count == desks.names.count,
              desks.names.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
        self.session = session
        revision = snapshot.revision
        self.desks = desks
    }

    func canSelect(_ name: String) -> Bool {
        !desks.suspended && desks.active != name && desks.names.contains(name)
    }

    func adjacent(step: Int) -> String? {
        guard !desks.suspended, desks.names.count > 1, let index = desks.names.firstIndex(of: desks.active) else { return nil }
        return desks.names[(index + step + desks.names.count) % desks.names.count]
    }
}

struct DeskPicker: View {
    @ObservedObject var store: Store
    let state: DeskPickerState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let selected = store.switchingDesk ?? state.desks.active
        HStack(spacing: 14) {
            Label("Desks", systemImage: "rectangle.3.group")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.dim)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(state.desks.names, id: \.self) { name in
                            DeskButton(name: name, active: name == selected,
                                       busy: store.busyDesk == name && store.changingScreenMode == nil) {
                                store.selectDesk(name, from: state)
                            }
                            .id(name)
                        }
                    }
                }
                .frame(minWidth: 130, maxHeight: 30)
                .disabled(state.desks.suspended || store.busyDesk != nil)
                .onAppear { proxy.scrollTo(selected, anchor: .center) }
                .onChange(of: selected) { _, active in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { proxy.scrollTo(active, anchor: .center) }
                }
            }
            if let mode = DeskScreenModeState(store.snap) {
                DeskScreenModeMenu(store: store, state: mode)
            }
            if state.desks.suspended {
                Label("Return to a linked desktop to switch", systemImage: "pause.circle")
                    .foregroundStyle(Theme.accent)
            } else {
                if state.desks.linked, let display = state.desks.display {
                    Label(display, systemImage: "link")
                        .lineLimit(1)
                        .help("This desk follows the macOS desktop on \(display).")
                }
                if state.desks.names.count > 1 && store.showsDeskShortcuts {
                    HStack(spacing: 5) {
                        KeyCap(label: "⌃[")
                        KeyCap(label: "⌃]")
                        Text("Switch desk")
                    }
                    .fixedSize()
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.dim)
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
    }
}

private struct DeskButton: View {
    let name: String
    let active: Bool
    let busy: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().controlSize(.mini).tint(active ? .black : .white)
                } else if active { Image(systemName: "checkmark.circle.fill") }
                Text(name).lineLimit(1)
            }
            .font(.system(size: 13, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? Color.black : Color.white)
            .padding(.horizontal, 13)
            .frame(height: 30)
            .background(Capsule().fill(active ? Theme.accent : (hovering ? Theme.cardHover : Theme.line)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(active ? (busy ? "Switching to \(name)" : "Current desk") : "Switch all displays to \(name)")
        .accessibilityLabel("Desk \(name)")
        .accessibilityValue(busy && active ? "Switching" : "")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
