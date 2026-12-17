import AppKit
import Darwin

struct NativeSpaceInventory: Codable, Equatable, Sendable {
    let separateDisplays: Bool
    let displays: [Display]

    struct Display: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let isMain: Bool
        let current: UInt64
        let spaces: [Space]
    }

    struct Space: Codable, Equatable, Sendable {
        let id: UInt64
        let uuid: String?
        let type: Int
    }
}

@MainActor
enum NativeSpaces {
    private static let reader = SkyLightReader()

    static func inventory() -> NativeSpaceInventory? {
        // AppKit can report the wrong separate-Spaces setting before application initialization.
        guard NSApp != nil, let reader else { return nil }
        let separate = NSScreen.screensHaveSeparateSpaces
        let mainID = CGMainDisplayID()
        var screens: [Screen] = []
        for screen in NSScreen.screens {
            guard let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let id = screen.airframeDisplayUUID else { return nil }
            screens.append(Screen(id: id, name: screen.localizedName, isMain: display == mainID))
        }
        guard let rows = reader.displays() else { return nil }
        return parseInventory(rows: rows, screens: screens, separateDisplays: separate)
    }

    static func isAnimating(_ display: String) -> Bool {
        reader?.isAnimating(display) == true
    }

    /// Ask for one window at a time. A multi-window request returns a union and loses ownership.
    static func spaces(for nativeID: UInt32) -> Set<UInt64>? {
        guard let result = surfaceSpaces(for: nativeID), !result.isEmpty else { return nil }
        return result
    }

    /// Menu bar backing surfaces may be unattached to every Space. Preserve
    /// that distinction from a failed lookup for the windowless-app review.
    static func surfaceSpaces(for nativeID: UInt32) -> Set<UInt64>? {
        guard nativeID != 0, NSApp != nil, let values = reader?.spaceIDs(for: nativeID) else { return nil }
        return values.isEmpty ? [] : parseMembership(values)
    }

    struct Screen: Sendable {
        let id: String
        let name: String
        let isMain: Bool
    }

    // Keep parsing separate from AppKit so tests can model display hot-plug and Space transitions.
    static func parseInventory(rows: [[String: Any]], screens: [Screen], separateDisplays: Bool) -> NativeSpaceInventory? {
        let primary = screens.filter(\.isMain)
        guard primary.count == 1, let main = primary.first,
              rows.count == (separateDisplays ? screens.count : 1) else { return nil }

        // SkyLight and NSScreen can enumerate the same monitors in different orders.
        var byID: [String: Screen] = [:]
        for screen in screens {
            let key = screen.id.lowercased()
            guard !key.isEmpty, byID[key] == nil else { return nil }
            byID[key] = screen
        }
        var displays: [String: NativeSpaceInventory.Display] = [:]
        var seenSpaces = Set<UInt64>()
        for row in rows {
            guard let identifier = row["Display Identifier"] as? String else { return nil }
            let key = identifier.lowercased()
            let screen: Screen
            if key == "main" || key.isEmpty {
                guard !separateDisplays || screens.count == 1 else { return nil }
                screen = main
            } else {
                guard let match = byID[key], separateDisplays || match.isMain else { return nil }
                screen = match
            }
            guard displays[screen.id] == nil,
                  let current = row["Current Space"] as? [String: Any],
                  let active = spaceID(current),
                  let rawSpaces = row["Spaces"] as? [[String: Any]] else { return nil }

            var spaces: [NativeSpaceInventory.Space] = []
            for value in rawSpaces {
                guard let id = spaceID(value), seenSpaces.insert(id).inserted,
                      let kind = unsigned(value["type"]), let type = Int(exactly: kind),
                      value["uuid"] == nil || value["uuid"] is String else { return nil }
                let uuid = value["uuid"] as? String
                spaces.append(.init(id: id, uuid: uuid?.isEmpty == false ? uuid : nil, type: type))
            }
            // Never substitute the first ordinary desktop during a fullscreen transition.
            guard let selected = spaces.first(where: { $0.id == active }) else { return nil }
            if let type = current["type"], unsigned(type) != UInt64(selected.type) { return nil }
            if let rawUUID = current["uuid"] {
                guard let uuid = rawUUID as? String else { return nil }
                if let listed = selected.uuid, !uuid.isEmpty, uuid.lowercased() != listed.lowercased() { return nil }
            }
            displays[screen.id] = .init(
                id: separateDisplays ? screen.id : "Main",
                name: screen.name,
                isMain: screen.isMain,
                current: active,
                spaces: spaces,
            )
        }
        let ordered = screens.compactMap { displays[$0.id] }
        return NativeSpaceInventory(separateDisplays: separateDisplays, displays: ordered)
    }

    static func parseMembership(_ values: [Any]) -> Set<UInt64>? {
        guard !values.isEmpty else { return nil }
        var result = Set<UInt64>()
        for value in values {
            guard let id = unsigned(value), id > 0 else { return nil }
            result.insert(id)
        }
        return result
    }

    private static func spaceID(_ fields: [String: Any]) -> UInt64? {
        guard let id = unsigned(fields["ManagedSpaceID"] ?? fields["id64"]), id > 0 else { return nil }
        if let alternate = fields["id64"], unsigned(alternate) != id { return nil }
        return id
    }

    private static func unsigned(_ value: Any?) -> UInt64? {
        // NSNumber bridges booleans to 0/1 and uint64Value truncates fractional and negative values.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return UInt64(exactly: number)
    }
}

/// All private ABI declarations and retained CF objects stay behind this read-only boundary.
/// The library handle must outlive the function pointers obtained from it.
@safe private final class SkyLightReader {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias DisplayAnimating = @convention(c) (Int32, CFString) -> Bool
    private typealias CopyDisplays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopySpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private let handle: UnsafeMutableRawPointer
    private let connection: MainConnection
    private let displayAnimating: DisplayAnimating?
    private let copyDisplays: CopyDisplays
    private let copySpaces: CopySpaces

    init?() {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        guard let handle = unsafe dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        guard let connection = unsafe dlsym(handle, "SLSMainConnectionID"),
              let displays = unsafe dlsym(handle, "SLSCopyManagedDisplaySpaces"),
              let spaces = unsafe dlsym(handle, "SLSCopySpacesForWindows") else {
            unsafe dlclose(handle)
            return nil
        }
        unsafe self.handle = handle
        self.connection = unsafe unsafeBitCast(connection, to: MainConnection.self)
        // Optional. The AppKit notification still drives reconciliation when
        // this hint is unavailable on a later macOS version.
        if let moving = unsafe dlsym(handle, "SLSManagedDisplayIsAnimating") {
            self.displayAnimating = unsafe unsafeBitCast(moving, to: DisplayAnimating.self)
        } else {
            self.displayAnimating = nil
        }
        unsafe self.copyDisplays = unsafeBitCast(displays, to: CopyDisplays.self)
        unsafe self.copySpaces = unsafeBitCast(spaces, to: CopySpaces.self)
    }

    deinit { unsafe dlclose(handle) }

    func isAnimating(_ display: String) -> Bool {
        guard let displayAnimating else { return false }
        let cid = connection()
        guard cid > 0 else { return false }
        return displayAnimating(cid, display as CFString)
    }

    func displays() -> [[String: Any]]? {
        let cid = connection()
        guard cid > 0 else { return nil }
        return unsafe copyDisplays(cid)?.takeRetainedValue() as? [[String: Any]]
    }

    func spaceIDs(for nativeID: UInt32) -> [Any]? {
        let cid = connection()
        guard cid > 0 else { return nil }
        let allSpaces: Int32 = 7
        let windows = [NSNumber(value: nativeID)] as CFArray
        return unsafe copySpaces(cid, allSpaces, windows)?.takeRetainedValue() as? [Any]
    }
}
