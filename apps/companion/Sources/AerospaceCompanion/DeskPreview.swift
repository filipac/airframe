import AirframeProtocol
import AppKit

/// Display-only data. Neither a cached desk nor a preview RPC can supply a
/// command target, a revision for a write, a scene, or browser tab previews.
struct DeskPreview {
    let snapshot: Snapshot
    var thumbnails: [Int: NSImage] = [:]

    /// A logical ID can acquire a different native window when tabs change.
    /// Never reuse an image across desks, instances, or native window changes.
    func images(matching next: Snapshot) -> [Int: NSImage] {
        guard !thumbnails.isEmpty, snapshot.session == next.session,
              snapshot.desks?.active == next.desks?.active else { return [:] }
        let previous = Dictionary(uniqueKeysWithValues: snapshot.windows.map { ($0.id, $0) })
        var result: [Int: NSImage] = [:]
        for window in next.windows {
            guard let old = previous[window.id], let native = old.nativeId, native > 0,
                  native == window.nativeId, old.bundleId == window.bundleId,
                  old.title.isEmpty || window.title.isEmpty || old.title == window.title else { continue }
            result[window.id] = thumbnails[window.id]
        }
        return result
    }

    static func compatible(_ a: Snapshot, _ b: Snapshot) -> Bool {
        guard case .airframe = a.session, a.session == b.session,
              let lhs = a.desks, let rhs = b.desks, !lhs.suspended, !rhs.suspended else { return false }
        return lhs.names == rhs.names && lhs.display == rhs.display &&
            lhs.desktopCount == rhs.desktopCount && a.monitors == b.monitors
    }
}

/// Only remember recently *confirmed* outgoing desks. This cache is local to
/// the running Companion. Speculative reads and images are never saved here.
struct DeskPreviewCache {
    private var recent: [DeskPreview] = []

    mutating func update(from old: Snapshot, thumbnails: [Int: NSImage], to next: Snapshot) {
        guard DeskPreview.compatible(old, next) else { recent = []; return }
        if old.desks?.active != next.desks?.active {
            // Bound retained full-color images even for a very large desktop.
            let ids = Set(old.windows.prefix(24).map(\.id))
            let preview = DeskPreview(snapshot: old, thumbnails: thumbnails.filter { ids.contains($0.key) })
            recent.insert(preview, at: 0)
            recent = Array(recent.prefix(3))
        }
        guard !recent.isEmpty else { return }
        let active = Set(next.windows.map(\.id))
        recent.removeAll { item in
            item.snapshot.desks?.active == next.desks?.active ||
                item.snapshot.windows.contains { active.contains($0.id) }
        }
    }

    func preview(for desk: String, from source: Snapshot) -> DeskPreview? {
        recent.first { $0.snapshot.desks?.active == desk && DeskPreview.compatible($0.snapshot, source) }
    }

    mutating func invalidate(_ desk: String) {
        recent.removeAll { $0.snapshot.desks?.active == desk }
    }
}

struct DeskSwitch {
    let id = UUID()
    let target: String
    var preview: DeskPreview?
    /// The command may complete before the latest state-changed event is read.
    /// Keep the preview read-only until that revision arrives.
    var result: BatchResult?
    var retryRevision: UInt64?
}
