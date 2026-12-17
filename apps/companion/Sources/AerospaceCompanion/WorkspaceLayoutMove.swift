import AirframeProtocol

/// One manager transaction. Replaying individual window moves would lose nested splits and zoom.
struct WorkspaceLayoutMove: Equatable {
    let source: String
    let destination: String
    let revision: UInt64
    private let session: ManagerSession
    private let desk: String?
    private let members: Set<Int>

    var command: [String] { ["move-workspace", "--workspace", source, "--", destination] }

    private static func available(in snapshot: Snapshot) -> Bool {
        guard case .airframe = snapshot.session, snapshot.desks?.suspended != true else { return false }
        return snapshot.capabilities.isSuperset(of: ["move-workspace", "expected-revision"])
    }

    static func choices(for source: AWorkspace, in snapshot: Snapshot) -> [Self] {
        guard available(in: snapshot), let revision = snapshot.revision,
              source.session == snapshot.session, snapshot.workspaces.contains(source) else { return [] }
        let members = Set(snapshot.windows(in: source.name).map(\.id))
        guard !members.isEmpty else { return [] }
        let occupied = Set(snapshot.windows.map(\.workspace))
        return snapshot.workspaces.compactMap { target in
            guard target.session == source.session, target.groups.isEmpty,
                  !occupied.contains(target.name), !target.name.isEmpty else { return nil }
            return Self(source: source.name, destination: target.name, revision: revision,
                        session: source.session, desk: snapshot.desks?.active, members: members)
        }
    }

    func isCurrent(in snapshot: Snapshot) -> Bool {
        Self.available(in: snapshot) && session == snapshot.session && desk == snapshot.desks?.active &&
            revision == snapshot.revision && Set(snapshot.windows(in: source).map(\.id)) == members &&
            snapshot.windows(in: destination).isEmpty &&
            !snapshot.workspaces.contains { $0.name == destination && !$0.groups.isEmpty }
    }

    func reversed(in snapshot: Snapshot) -> Self? {
        // A nonpersistent source may have disappeared while empty. Airframe can recreate it by name.
        guard let revision = snapshot.revision else { return nil }
        let inverse = Self(source: destination, destination: source, revision: revision,
                           session: session, desk: desk, members: members)
        return inverse.isCurrent(in: snapshot) ? inverse : nil
    }
}
