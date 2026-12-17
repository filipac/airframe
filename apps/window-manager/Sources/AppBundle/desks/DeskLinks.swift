import Foundation

/// Resolve the driving display by identity and ordinary desktops by UUID. A desktop
/// with an empty UUID (often the original desktop) gets a display-scoped fallback.
struct DeskLinks: Equatable {
    let names: [String]
    let display: NativeSpaceInventory.Display
    let links: [UInt64: String]
    let nativeVisible: Set<UInt64>
    let separate: Bool

    var current: String? { links[display.current] }
    var ordinary: [NativeSpaceInventory.Space] { display.spaces.filter { $0.type == 0 } }
    var isOrdinary: Bool { ordinary.contains { $0.id == display.current } }

    static func key(_ space: NativeSpaceInventory.Space, _ display: NativeSpaceInventory.Display) -> String {
        if let uuid = space.uuid, !uuid.isEmpty { return display.id + ":" + uuid }
        return display.id + ":native-" + String(space.id)
    }

    init?(config: DesksConfig, inventory: NativeSpaceInventory, stored: [String: String]) {
        let matches = inventory.displays.filter {
            !inventory.separateDisplays || (config.display == "main" ? $0.isMain : $0.name == config.display)
        }
        guard matches.count == 1, let display = matches.first else { return nil }
        self.display = display
        names = config.names
        separate = inventory.separateDisplays
        nativeVisible = Set(inventory.displays.compactMap { screen in
            screen.spaces.contains(where: { $0.id == screen.current && $0.type == 0 }) ? screen.current : nil
        })

        var result: [UInt64: String] = [:]
        let desktops = display.spaces.filter { $0.type == 0 }
        for space in desktops {
            if let name = stored[Self.key(space, display)], config.names.contains(name), !result.values.contains(name) {
                result[space.id] = name
            }
        }
        // Keep the original desktop as Home even when the new desktop is dragged to its left.
        let order = desktops.filter { $0.uuid == nil } + desktops.filter { $0.uuid != nil }
        for space in order where result[space.id] == nil {
            if let name = config.names.first(where: { !result.values.contains($0) }) { result[space.id] = name }
        }
        links = result
    }

    func rebindingCurrent(to name: String, stored: [String: String]) -> [String: String]? {
        guard names.contains(name), let space = ordinary.first(where: { $0.id == display.current }) else { return nil }
        var result = stored
        let previous = current
        for other in ordinary where other.id != display.current {
            let key = Self.key(other, display)
            result[key] = links[other.id] == name ? previous : links[other.id]
        }
        result[Self.key(space, display)] = name
        return result
    }

    /// Only a unique change of ordinary native Space represents a user transfer.
    /// Never reassign sticky windows, native fullscreen windows or unrecognized IDs.
    func destination(before: Set<UInt64>?, after: Set<UInt64>?) -> String? {
        guard let before, before.count == 1, let old = before.first,
              let after, after.count == 1, let new = after.first,
              old != new, links[old] != nil else { return nil }
        return links[new]
    }
}
