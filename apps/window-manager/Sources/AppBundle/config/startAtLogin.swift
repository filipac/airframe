import Common
import ServiceManagement

// AeroSpace owns its own login setting. Only an explicit Airframe setting
// may change ours, and trials never register a login item.
@MainActor
func syncStartAtLogin() {
    guard !serverArgs.trial, !serverArgs.isReadOnly, !isDebug,
          let enabled = config.airframeLogin else { return }
    let service = SMAppService.mainApp
    if enabled { try? service.register() }
    else if service.status == .enabled { try? service.unregister() }
}
