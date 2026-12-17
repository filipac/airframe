public struct GroupZoomCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .groupZoom,
        help: group_zoom_help_generated,
        flags: ["--window-id": windowIdSubArgParser()],
        posArgs: [ArgParser(\.toggle, parseExplicitToggle)],
    )

    public var toggle: ToggleEnum = .toggle
}

func parseGroupZoomCmdArgs(_ args: StrArrSlice) -> ParsedCmd<GroupZoomCmdArgs> {
    parseSpecificCmdArgs(GroupZoomCmdArgs(rawArgs: args), args)
}

func parseExplicitToggle(i: PosArgParserInput) -> ParsedCliArgs<ToggleEnum> {
    switch i.arg {
        case "toggle": .succ(.toggle, advanceBy: 1)
        case "on", "off": parseToggleEnum(i: i)
        default: .fail("Can't parse '\(i.arg)'. Possible values: toggle|on|off", advanceBy: 1)
    }
}
