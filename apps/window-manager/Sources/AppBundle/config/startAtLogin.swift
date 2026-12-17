import AirframeProtocol
import Common
import Foundation
import ServiceManagement

/// Leave a disabled login item in the user's hands. Registering it again
/// on every config reload cannot grant approval in System Settings.
enum LoginItemChange: Equatable {
    case none, register, unregister

    static func plan(enabled: Bool?, status: SMAppService.Status) -> Self {
        guard let enabled else { return .none }
        switch status {
            case .enabled, .requiresApproval: return enabled ? .none : .unregister
            case .notRegistered, .notFound: return enabled ? .register : .none
            @unknown default: return .none
        }
    }

    static func apply(_ enabled: Bool, to service: SMAppService) throws {
        switch plan(enabled: enabled, status: service.status) {
            case .register: try service.register()
            case .unregister: try service.unregister()
            case .none: break
        }
    }
}

// AeroSpace owns its own login setting. Only an explicit Airframe setting
// may change ours, and trials never register a login item.
@MainActor
func syncStartAtLogin() {
    guard !serverArgs.trial, !serverArgs.isReadOnly, !isDebug, !isUnitTest,
          let enabled = config.airframeLogin else { return }
    do {
        try LoginItemChange.apply(enabled, to: .mainApp)
    } catch {
        ConfigReloadHUD.shared.show(title: "Login item", details: [error.localizedDescription], isError: true)
    }
}

/// Run from the installed bundle before the manager lock, Accessibility
/// check, or window registration. Never start a second manager to opt in.
enum LoginItemCommand: String, Sendable {
    case status, sync

    @MainActor func run() -> Never {
        let service = SMAppService.mainApp
        var requested: Bool?
        if self == .sync {
            guard !isDebug, LocalClient.fixtureID == nil, Bundle.main.bundleURL.pathExtension == "app" else {
                exit(EXIT_CODE_TWO, err: "Run --login-item sync from the installed release of Airframe.app.")
            }
            let parsed = readConfig(forceConfigUrl: nil).parseConfigResult
            guard parsed.errors.isEmpty, let enabled = parsed.config.airframeLogin else {
                exit(EXIT_CODE_TWO, err: "Set start-at-login in a valid Airframe JSON5 config first.")
            }
            requested = enabled
            do {
                try LoginItemChange.apply(enabled, to: service)
            } catch {
                exit(EXIT_CODE_TWO, err: "Couldn’t update the login item. \(error.localizedDescription)")
            }
        }
        let status = service.status
        let label = switch status {
            case .enabled: "enabled"
            case .notRegistered: "not registered"
            case .requiresApproval: "requires approval in System Settings → General → Login Items"
            case .notFound: "not found"
            @unknown default: "unknown status"
        }
        let message = "Airframe login item · \(label) · \(Bundle.main.bundlePath)"
        if let requested, status != (requested ? .enabled : .notRegistered) {
            exit(EXIT_CODE_TWO, err: message)
        }
        exit(EXIT_CODE_ZERO, out: message)
    }
}
