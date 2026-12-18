import Foundation

/// A manager restart invalidates all logical window IDs and pending actions.
public struct ManagerStatus: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case managing, observing, disabled, starting }
    public let schema: Int
    public let instance: UUID
    public let role: Role
    public let capabilities: [String]
    public init(instance: UUID, role: Role) {
        schema = 1
        self.instance = instance
        self.role = role
        capabilities = ["snapshot", "state-changed", "group-zoom", "focus-group", "center-focus",
                        "desk", "desk-send-window", "move-workspace", "expected-revision", "config-reload-hud", "animated-layout"]
            + (role == .managing ? ["desk-preview", "desk-screen-mode", "trial-layout", "scrolling-columns", "column-actions", "column-pinning", "column-tools", "tiled-tabs", "debug-layout"] : [])
    }
}

public struct DesktopSnapshot: Codable, Equatable, Sendable {
    public var status: ManagerStatus
    public var revision: UInt64 = 0
    public var monitors: [Display] = []
    public var workspaces: [Space] = []
    public var windows: [ClientWindow] = []
    public var focusedMonitor: Int?
    public var focusedWindow: UInt64?
    public var mode: String?
    public var modes: [String] = []
    public var configPath: String = ""
    public var desks: Desks?

    public struct Desks: Codable, Equatable, Sendable {
        public let active: String
        public let names: [String]
        public let display: String?
        public let desktopCount: Int
        public let linked: Bool
        public let suspended: Bool

        public init(active: String, names: [String], display: String?, desktopCount: Int, linked: Bool, suspended: Bool) {
            self.active = active
            self.names = names
            self.display = display
            self.desktopCount = desktopCount
            self.linked = linked
            self.suspended = suspended
        }
    }

    public init(status: ManagerStatus) { self.status = status }

    public struct Display: Codable, Equatable, Sendable {
        public let id: Int
        public let name: String
        public let screenIndex: Int
        public let isMain: Bool
        public let uuid: String?
        public init(id: Int, name: String, screenIndex: Int, isMain: Bool, uuid: String? = nil) {
            self.id = id
            self.name = name
            self.screenIndex = screenIndex
            self.isMain = isMain
            self.uuid = uuid
        }
    }

    public struct ColumnStyle: Codable, Equatable, Sendable {
        public let center: String
        public let fixedWidths: Bool
        public let icons: Bool
        public let focusBorder: Bool
        public let dim: Int
        /// Absent on older managers and when the Option wheel shortcut is disabled.
        public let wrapOptionScroll: Bool?

        public init(center: String, fixedWidths: Bool, icons: Bool, focusBorder: Bool, dim: Int,
                    wrapOptionScroll: Bool? = nil) {
            self.center = center
            self.fixedWidths = fixedWidths
            self.icons = icons
            self.focusBorder = focusBorder
            self.dim = dim
            self.wrapOptionScroll = wrapOptionScroll
        }
    }

    /// Optional so a newer Companion can still read older managers.
    public struct ColumnControls: Codable, Equatable, Sendable {
        public let focusPinned: Bool
        public let followsConfig: Bool
        public let tabbed: Bool
        public let stackSize: Int
        public let canBalance: Bool
        public let style: ColumnStyle?

        public init(focusPinned: Bool, followsConfig: Bool, tabbed: Bool, stackSize: Int, canBalance: Bool,
                    style: ColumnStyle? = nil) {
            self.style = style
            self.focusPinned = focusPinned
            self.followsConfig = followsConfig
            self.tabbed = tabbed
            self.stackSize = stackSize
            self.canBalance = canBalance
        }
    }

    /// Actions available to the focused tile. Older managers omit this field.
    public struct TiledTabs: Codable, Equatable, Sendable {
        public let window: UInt64
        public let tabbed: Bool
        public let canToggle: Bool
        public let canJoinLeft: Bool
        public let canJoinRight: Bool
        // Build 13 exposes join and pop only. A missing move flag keeps the
        // new control hidden when connected to that manager.
        public let canMoveLeft: Bool?
        public let canMoveRight: Bool?

        public init(window: UInt64, tabbed: Bool, canToggle: Bool, canJoinLeft: Bool, canJoinRight: Bool,
                    canMoveLeft: Bool? = nil, canMoveRight: Bool? = nil) {
            self.window = window
            self.tabbed = tabbed
            self.canToggle = canToggle
            self.canJoinLeft = canJoinLeft
            self.canJoinRight = canJoinRight
            self.canMoveLeft = canMoveLeft
            self.canMoveRight = canMoveRight
        }
    }

    public struct Space: Codable, Equatable, Sendable {
        public let name: String
        public let monitor: Int
        public let focused: Bool
        public let visible: Bool
        public let layout: String
        public let groups: [Group]
        public let activeGroup: Int?
        public let zoomed: Bool
        public let centerFocusedWindow: UInt64?
        public let screenMode: String?
        /// Whole-column range on the current display. First is zero-based.
        public let scrollingFirst: Int?
        public let scrollingVisibleCount: Int?
        public let scrollingColumnCount: Int?
        public let scrollingWidths: [Double]?
        /// Maximum whole columns, independent of how many windows are open or manually resized.
        public let scrollingCapacity: Int?
        public let scrollingCentered: Bool?
        public let scrollingFocusedColumn: Int?
        public let scrollingFullWidthColumn: Int?
        /// Partial neighbors are previews, excluded from the visible count.
        public let scrollingPreviewColumns: [Int]?
        /// The fixed column occupies one slot outside the moving range.
        public let scrollingPinSide: String?
        public let scrollingPinnedWindow: UInt64?
        public let scrollingPinFocused: Bool?
        public let columnControls: ColumnControls?
        public let tiledTabs: TiledTabs?
        public init(name: String, monitor: Int, focused: Bool, visible: Bool, layout: String,
                    groups: [Group], activeGroup: Int?, zoomed: Bool, centerFocusedWindow: UInt64? = nil,
                    screenMode: String? = nil, scrollingFirst: Int? = nil,
                    scrollingVisibleCount: Int? = nil, scrollingColumnCount: Int? = nil, scrollingWidths: [Double]? = nil,
                    scrollingCapacity: Int? = nil, scrollingCentered: Bool? = nil,
                    scrollingFocusedColumn: Int? = nil, scrollingFullWidthColumn: Int? = nil,
                    scrollingPreviewColumns: [Int]? = nil, scrollingPinSide: String? = nil,
                    scrollingPinnedWindow: UInt64? = nil, scrollingPinFocused: Bool? = nil,
                    columnControls: ColumnControls? = nil, tiledTabs: TiledTabs? = nil) {
            self.name = name
            self.monitor = monitor
            self.focused = focused
            self.visible = visible
            self.layout = layout
            self.groups = groups
            self.activeGroup = activeGroup
            self.zoomed = zoomed
            self.centerFocusedWindow = centerFocusedWindow
            self.screenMode = screenMode
            self.scrollingFirst = scrollingFirst
            self.scrollingVisibleCount = scrollingVisibleCount
            self.scrollingColumnCount = scrollingColumnCount
            self.scrollingWidths = scrollingWidths
            self.scrollingCapacity = scrollingCapacity
            self.scrollingCentered = scrollingCentered
            self.scrollingFocusedColumn = scrollingFocusedColumn
            self.scrollingFullWidthColumn = scrollingFullWidthColumn
            self.scrollingPreviewColumns = scrollingPreviewColumns
            self.scrollingPinSide = scrollingPinSide
            self.scrollingPinnedWindow = scrollingPinnedWindow
            self.scrollingPinFocused = scrollingPinFocused
            self.columnControls = columnControls
            self.tiledTabs = tiledTabs
        }
    }

    /// Group indexes are zero-based and scoped to this revision. Address commands by logical window ID.
    public struct Group: Codable, Equatable, Sendable {
        public let windows: [UInt64]
        public let recent: UInt64
        public let layout: String
        public let weight: Double
        public init(windows: [UInt64], recent: UInt64, layout: String, weight: Double) {
            self.windows = windows
            self.recent = recent
            self.layout = layout
            self.weight = weight
        }
    }

    public struct ClientWindow: Codable, Equatable, Sendable {
        public let id: UInt64
        public let nativeId: UInt32?
        public let pid: Int32
        public let app: String
        public let bundleId: String
        public let title: String
        public let workspace: String
        public let layout: String
        public let fullscreen: Bool
        public let suppressedByZoom: Bool
        public init(id: UInt64, nativeId: UInt32?, pid: Int32, app: String, bundleId: String,
                    title: String, workspace: String, layout: String, fullscreen: Bool, suppressedByZoom: Bool) {
            self.id = id
            self.nativeId = nativeId
            self.pid = pid
            self.app = app
            self.bundleId = bundleId
            self.title = title
            self.workspace = workspace
            self.layout = layout
            self.fullscreen = fullscreen
            self.suppressedByZoom = suppressedByZoom
        }
    }
}
