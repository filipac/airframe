public struct CenterFocusCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .centerFocus,
        help: center_focus_help_generated,
        flags: ["--window-id": windowIdSubArgParser()],
        posArgs: [ArgParser(\.toggle, parseExplicitToggle)],
    )

    public var toggle: ToggleEnum = .toggle
}
