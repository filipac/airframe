import Foundation
import PrivateApi

extension NativeSpaces {
    /// Only the explicit desk send action may request a native move.
    static func moveWindow(_ nativeID: UInt32, from source: UInt64, to destination: UInt64) async -> Bool {
        guard #available(macOS 26.4, *) else { return false }
        return await NativeSpaceMove.perform(
            nativeID, from: source, to: destination,
            inventory: inventory,
            membership: spaces(for:),
            request: AirframeRequestNativeSpaceMove,
            wait: { try await Task.sleep(for: $0) },
        )
    }
}

@MainActor
enum NativeSpaceMove {
    private static var inFlight = Set<UInt32>()

    static func isPending(_ nativeID: UInt32) -> Bool { inFlight.contains(nativeID) }

    /// Keep preflight and verification testable without calling any window-management API.
    static func perform(
        _ nativeID: UInt32,
        from source: UInt64,
        to destination: UInt64,
        inventory: () -> NativeSpaceInventory?,
        membership: (UInt32) -> Set<UInt64>?,
        request: (UInt32, UInt64) -> Bool,
        wait: (Duration) async throws -> Void,
    ) async -> Bool {
        guard nativeID != 0, source != 0, destination != 0, source != destination,
              !Task.isCancelled, inFlight.insert(nativeID).inserted else { return false }
        defer { inFlight.remove(nativeID) }

        // A stale selection, a fullscreen Space or a window pinned to several Spaces is ineligible.
        guard let before = inventory(),
              let display = before.displays.first(where: { $0.current == source }),
              display.spaces.contains(where: { $0.id == source && $0.type == 0 }),
              let target = display.spaces.first(where: { $0.id == destination && $0.type == 0 }),
              membership(nativeID) == [source],
              !Task.isCancelled, request(nativeID, destination) else { return false }

        // The bridge is asynchronous. Submit once, then poll only the requested window for up to 900 ms.
        for milliseconds in [0, 20, 40, 80, 160, 240, 360] {
            var interrupted = false
            if milliseconds > 0 {
                do {
                    try await wait(.milliseconds(milliseconds))
                } catch {
                    // Cancellation cannot undo the request. Check once for a completed transfer.
                    interrupted = true
                }
            }
            let observed = membership(nativeID)
            if observed == [destination] {
                // A monitor can be disconnected or a desktop replaced while the operation is pending.
                guard let after = inventory(), before.separateDisplays == after.separateDisplays else { return false }
                return after.displays.contains { $0.id == display.id && $0.spaces.contains(target) }
            }
            if interrupted { return false }
            if let observed, observed.contains(where: { $0 != source && $0 != destination }) { return false }
        }
        return false
    }
}
