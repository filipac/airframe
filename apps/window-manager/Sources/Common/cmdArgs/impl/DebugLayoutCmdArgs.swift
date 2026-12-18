public struct DebugLayoutCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .debugLayout,
        help: debug_layout_help_generated,
        flags: [:],
        posArgs: [ArgParser(\.toggle, parseExplicitToggle)],
    )

    public var toggle: ToggleEnum = .toggle
}
