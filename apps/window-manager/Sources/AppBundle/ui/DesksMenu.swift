import Common
import SwiftUI

@MainActor
struct DesksMenu: View {
    let state: DeskMenuState

    var title: String {
        let label = "Desk \(state.active)"
        if state.suspended { return label + " · Paused" }
        return state.linked ? label + " · Native Space" : label
    }

    static func linkNote(persist: Bool) -> String {
        persist ? "Space links persist across launches." : "Space links last until Airframe quits."
    }

    var canBind: Bool {
        !state.suspended && state.display != nil && state.desktopCount > 0
    }

    func canSelect(_ name: String) -> Bool {
        !state.suspended && name != state.active && state.names.contains(name)
    }

    var body: some View {
        Menu(title, systemImage: "rectangle.stack") {
            if state.suspended {
                Text("Return to a regular desktop to switch desks.")
            } else {
                Text("Switch on all displays")
            }
            ForEach(state.names, id: \.self) { name in
                Button(name, systemImage: name == state.active ? "checkmark" : "rectangle.stack") {
                    perform(name, binding: false)
                }
                .disabled(!canSelect(name))
            }
            Divider()
            if let display = state.display, state.desktopCount > 0 {
                Text("\(display) · \(state.desktopCount) \(state.desktopCount == 1 ? "desktop" : "desktops")")
            }
            Menu("Link Current Space to Desk", systemImage: "link") {
                Text(Self.linkNote(persist: DeskActions.persist))
                Text("Layouts last until Airframe quits.")
                Divider()
                ForEach(state.names, id: \.self) { name in
                    Button(name) { perform(name, binding: true) }
                }
            }
            .disabled(!canBind)
            Button("How Native Swipes Work…", systemImage: "questionmark.circle") { showHelp() }
        }
    }

    private func perform(_ name: String, binding: Bool) {
        Task.startUnstructured {
            let problem: String?
            if DeskActions.state != state {
                problem = "The desk or display changed while the menu was open. Reopen the menu and choose a desk again."
            } else if binding {
                problem = await DeskActions.bindCurrent(name)
            } else {
                problem = await DeskActions.select(name)
            }
            if let problem {
                MessageModel.shared.message = Message(
                    type: .management,
                    description: binding ? "Airframe could not link this Space" : "Airframe could not switch desks",
                    body: problem, containsWarnings: false,
                )
            }
        }
    }

    private func showHelp() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Switch desks across all displays"
        let display = state.display ?? "your chosen display"
        alert.informativeText = """
            Choose a desk here to recall all displays together. Airframe keeps each layout until you quit. \
            Airframe uses Control–Left or Control–Right to switch linked desktops. Unlinked desks stay on the same desktop.

            To use native swipes, switch to a regular desktop on \(display), open this menu, \
            then choose Link Current Space to Desk. Repeat on the other desktops. \
            Swiping to a linked Space recalls its desk on all displays.

            \(Self.linkNote(persist: DeskActions.persist))
            """
        alert.addButton(withTitle: "Done")
        alert.runModal()
    }
}
