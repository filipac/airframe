import Common
import Foundation

/// A file watch catches in-place changes. A parent watch survives editors swapping
/// in a new inode. Also watch the resolved parent for symlinked dotfiles.
private final class FileWatchToken {
    private let source: DispatchSourceFileSystemObject

    init?(_ url: URL, notify: @escaping @MainActor @Sendable () -> Void) {
        let fd = unsafe open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename, .revoke, .attrib, .extend], queue: .main
        )
        source.setEventHandler { MainActor.checkIsolated { notify() } }
        source.setCancelHandler { close(fd) }
        source.activate()
    }

    deinit { source.cancel() }
}

@MainActor
final class ConfigFileWatcher {
    let url: URL
    private var sources: [FileWatchToken] = []
    private var debounce: Task<Void, Never>?
    private var last: Data?
    private var resolvedParent: URL?
    private let delay: Duration
    private var delivering = false
    private var pending = false
    private let onChange: @MainActor (Data?) async -> Void

    init(url: URL, delay: Duration = .milliseconds(230), onChange: @escaping @MainActor (Data?) async -> Void) {
        self.url = url
        self.delay = delay
        self.onChange = onChange
        arm()
        last = try? Data(contentsOf: url)
    }

    func stop() {
        debounce?.cancel()
        debounce = nil
        sources = []
        pending = false
    }

    private func arm() {
        // Foundation can't resolve a dangling symlink. Hold on to the last target
        // directory until its replacement arrives, even if a save spans two events.
        let parent = url.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: url.path) {
            resolvedParent = url.resolvingSymlinksInPath().deletingLastPathComponent()
        } else if let raw = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            resolvedParent = URL(filePath: raw, relativeTo: parent).standardizedFileURL.deletingLastPathComponent()
        }
        let paths: Set<URL> = [url, parent, resolvedParent ?? parent]
        sources = paths.compactMap { path in
            FileWatchToken(path) { [weak self] in self?.changed() }
        }
    }

    private func changed() {
        guard !sources.isEmpty else { return }
        debounce?.cancel()
        debounce = Task { @MainActor [weak self, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !self.sources.isEmpty else { return }
            self.debounce = nil
            await self.deliver()
        }
    }

    private func deliver() async {
        if delivering { pending = true; return }
        delivering = true
        defer { delivering = false }
        repeat {
            pending = false
            // Re-arm even if an atomic save did not change a byte, or a parser
            // rejected this version. The next write may use the new file in place.
            arm()
            let data = try? Data(contentsOf: url)
            guard data != last else { return }
            last = data
            await onChange(data)
        } while pending
    }
}

@MainActor private var currentWatcher: ConfigFileWatcher?

@MainActor func syncConfigFileWatcher() {
    guard !isUnitTest, !serverArgs.isReadOnly, config.autoReloadConfig else {
        currentWatcher?.stop()
        currentWatcher = nil
        return
    }
    let url = configUrl
    if currentWatcher?.url == url { return }
    currentWatcher?.stop()
    currentWatcher = ConfigFileWatcher(url: url) { data in
        guard configUrl == url, config.autoReloadConfig else { return }
        guard let data, !data.isEmpty else {
            if config.showReloadHUD {
                ConfigReloadHUD.shared.show(title: "Config unavailable", details: [
                    "\(url.lastPathComponent) is missing, empty or unreadable",
                    "Kept your previous settings",
                ], isError: true)
            }
            return
        }
        let result = await reloadConfig_nonCancellable(forceConfigUrl: url, observed: data)
        if result.appliedChanges, TrayMenuModel.shared.isEnabled {
            scheduleCancellableCompleteRefreshSession(.configAutoReload)
        }
    }
}

