import Common
import Darwin
import Foundation
import Network

let usage =
    """
    USAGE: \(CommandLine.arguments.first ?? "airframe") [-h|--help] [-v|--version] <subcommand> [<args>...]

    AIRFRAME:
      doctor [--config-path <path>] [--json]   Validate configuration offline
      status [--json]                    Show the running manager's role and identity
      snapshot [--json]                  Read a consistent desktop snapshot

    SUBCOMMANDS:
    \(subcommandDescriptions.sortedBy { $0[0] }.toPaddingTable(columnSeparator: "   ").joined(separator: "\n"))
    """

@main
struct Main {
    static func main() async {
        unsafe _isUnitTest = false
        let args = CommandLine.arguments.slice(1...) ?? []

        if args.isEmpty {
            exit(EXIT_CODE_TWO, err: usage)
        }
        if args.first == "--help" || args.first == "-h" {
            exit(EXIT_CODE_ZERO, out: usage)
        }

        if args.first == "doctor" {
            let doctor = Process()
            doctor.executableURL = Bundle.main.executableURL?.resolvingSymlinksInPath()
                .deletingLastPathComponent().appendingPathComponent("AirframeApp")
            doctor.arguments = ["--check-config"] + args.dropFirst()
            do {
                try doctor.run()
                doctor.waitUntilExit()
                exit(doctor.terminationStatus)
            } catch {
                exit(EXIT_CODE_TWO, err: "Could not start the Airframe config checker. Keep the CLI beside AirframeApp.")
            }
        }

        if args.first == "--version" || args.first == "-v" {
            let connection = NWConnection(to: NWEndpoint.unix(path: socketPath), using: .tcp)
            let serverVersionAndHash: String?
            switch await connection.initConnection().error {
                case nil:
                    let ans = await run(connection, [], stdin: "", windowId: nil, workspace: nil, failExitCode: EXIT_CODE_TWO)
                    serverVersionAndHash = ans.serverVersionAndHash
                case .nwError(let e):
                    eprint(e.localizedDescription)
                    serverVersionAndHash = nil
                case .customError(let msg):
                    exit(EXIT_CODE_TWO, err: msg)
            }
            print(
                """
                airframe CLI client version: \(cliClientVersionAndHash)
                Airframe.app server version: \(serverVersionAndHash ?? "Unknown. The server is not responding")
                """,
            )
            if serverVersionAndHash != nil && cliClientVersionAndHash != serverVersionAndHash {
                eprint(
                    """
                    Warning: Airframe client/server versions don't match. Possible fixes:
                      - Restart Airframe.app (server restart is required after each update)
                      - Reinstall and restart Airframe (corrupted installation)
                    """,
                )
            }
            exit(EXIT_CODE_ZERO)
        }

        if args.first == "status" || args.first == "snapshot" {
            if args.last == "--help" || args.last == "-h" {
                exit(EXIT_CODE_ZERO, out: "USAGE: airframe " + (args.first ?? "") + " [--json]")
            }
            let connection = NWConnection(to: .unix(path: socketPath), using: .tcp)
            guard await connection.initConnection().error == nil else {
                exit(EXIT_CODE_TWO, err: "Airframe is not running")
            }
            var query = args.toArray()
            var instance: UUID?
            if query.first == "snapshot", query.count >= 3, query[query.count - 2] == "--instance" {
                guard let id = UUID(uuidString: query[query.count - 1]) else { exit(EXIT_CODE_TWO, err: "Expected a manager UUID") }
                instance = id
                query.removeLast(2)
            }
            let reply = await run(connection, query.slice, stdin: "", windowId: nil, workspace: nil,
                                  failExitCode: EXIT_CODE_TWO, instance: instance)
            exit(reply.exitCode, out: reply.stdout.isEmpty ? nil : reply.stdout, err: reply.stderr.isEmpty ? nil : reply.stderr)
        }

        let parsedArgs: any CmdArgs
        switch parseCmdArgs(args) {
            // Optimizations
            case .cmd(_ as TrueCmdArgs): exit(ConditionalExitCode._true.rawValue)
            case .cmd(_ as FalseCmdArgs): exit(ConditionalExitCode._false.rawValue)

            case .cmd(let _parsedArgs): parsedArgs = _parsedArgs
            case .help(let help): exit(EXIT_CODE_ZERO, out: help)
            case .failure(let e): exit(e.exitCode, err: e.msg)
        }

        let failExitCode = parsedArgs.failExitCode

        let connection = NWConnection(to: NWEndpoint.unix(path: socketPath), using: .tcp)

        switch await connection.initConnection().error {
            case nil: break
            case .customError(let msg):
                exit(failExitCode, err: msg)
            case .nwError(let e):
                exit(failExitCode, err: "Can't connect to Airframe server. Is Airframe.app running?\n\(e.localizedDescription)")
        }

        var stdin = ""
        if parsedArgs.commonState.explicitStdinFlag == true ||
            // todo: drop after a couple of versions
            (parsedArgs.commonState.explicitStdinFlag != false && (parsedArgs is WorkspaceCmdArgs && (parsedArgs as! WorkspaceCmdArgs).target.val.isRelatve || parsedArgs is MoveNodeToWorkspaceCmdArgs && (parsedArgs as! MoveNodeToWorkspaceCmdArgs).target.val.isRelatve) && hasStdin())
        {
            if parsedArgs is WorkspaceCmdArgs && parsedArgs.commonState.explicitStdinFlag == nil ||
                parsedArgs is MoveNodeToWorkspaceCmdArgs && parsedArgs.commonState.explicitStdinFlag == nil
            {
                exit(
                    failExitCode,
                    err: """
                        ERROR: Implicit stdin is detected (stdin is not TTY). Implicit stdin was forbidden in AeroSpace v0.20.0.
                        1. Please supply '--stdin' flag to make stdin explicit and preserve old AeroSpace behavior
                        2. You can also use '--no-stdin' flag to behave as if no stdin was supplied
                        Breaking change issue: https://github.com/nikitabobko/AeroSpace/issues/1683
                        """,
                )
            }
            var index = 0
            while let line = readLine(strippingNewline: false) {
                stdin += line
                index += 1
                if index > 1000 {
                    exit(failExitCode, err: "stdin number of lines limit is exceeded")
                }
            }
        }

        let windowId = ProcessInfo.processInfo.environment[AEROSPACE_WINDOW_ID].flatMap(UInt64.init).map(OpaqueWindowId.init)
        let workspace = ProcessInfo.processInfo.environment[AEROSPACE_WORKSPACE]

        // Handle subscribe command specially
        if parsedArgs is SubscribeCmdArgs {
            await runSubscribe(connection, args, windowId: windowId, workspace: workspace, failExitCode: parsedArgs.failExitCode)
            exit(EXIT_CODE_ZERO) // Should not reach here
        }

        let reporter = (parsedArgs as? AgentTerminalCmdArgs)?.reportingArguments(
            session: ProcessInfo.processInfo.environment["AIRFRAME_AGENT_TAB"]
        ) ?? []
        let requestArgs = reporter.isEmpty ? args : (args.toArray() + reporter).slice
        let ans = await run(connection, requestArgs, stdin: stdin, windowId: windowId, workspace: workspace, failExitCode: failExitCode)

        if !ans.stdout.isEmpty { print(ans.stdout) }
        if !ans.stderr.isEmpty { eprint(ans.stderr) }
        if ans.exitCode != EXIT_CODE_ZERO && ans.serverVersionAndHash != cliClientVersionAndHash {
            eprint(
                """
                Warning: Airframe client/server versions don't match
                  - airframe CLI client version: \(cliClientVersionAndHash)
                  - Airframe.app server version: \(ans.serverVersionAndHash)
                  Possible fixes:
                  - Restart Airframe.app (server restart is required after each update)
                  - Reinstall and restart Airframe (corrupted installation)
                """,
            )
        }
        exit(ans.exitCode)
    }
}

func runSubscribe(_ connection: NWConnection, _ args: StrArrSlice, windowId: OpaqueWindowId?, workspace: String?, failExitCode: Int32) async {
    if let e = await connection.writeAtomic(ClientRequest(args: args.toArray(), stdin: "", windowId: windowId, workspace: workspace)).error {
        exit(failExitCode, err: "Failed to write to server socket: \(e)")
    }

    while true {
        switch await connection.readNonAtomic() {
            case .success(let data):
                if let str = String(data: data, encoding: .utf8) {
                    print(str)
                    unsafe fflush(stdout)
                } else {
                    exit(failExitCode, err: "Can't convert bytes to utf8 String")
                }
            case .failure(let e):
                exit(failExitCode, err: "runSubscribe error: \(e)")
        }
    }
}

func run(_ connection: NWConnection, _ args: StrArrSlice, stdin: String, windowId: OpaqueWindowId?, workspace: String?, failExitCode: Int32, instance: UUID? = nil) async -> ServerAnswer {
    var request = ClientRequest(args: args.toArray(), stdin: stdin, windowId: windowId, workspace: workspace)
    request.instance = instance
    if let e = await connection.writeAtomic(request).error {
        exit(failExitCode, err: "Failed to write to server socket: \(e)")
    }

    switch await connection.readNonAtomic() {
        case .success(let answer):
            return (try? JSONDecoder().decode(ServerAnswer.self, from: answer)) ?? exitT(EXIT_CODE_TWO, err: "Failed to parse server response: \(String(data: answer, encoding: .utf8).prettyDescription)")
        case .failure(let error):
            exit(failExitCode, err: "Failed to read from server socket: \(error)")
    }
}
