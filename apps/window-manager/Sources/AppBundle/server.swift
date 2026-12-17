import AppKit
import Common
import Network

/// flock is released by the kernel on exit, including a crash. Only its owner
/// may unlink a stale socket. Never remove a regular file or another user's path.
@MainActor
func acquireServerLock() {
    let dir = URL(filePath: socketPath).deletingLastPathComponent()
    let fm = FileManager.default
    do {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try fm.attributesOfItem(atPath: dir.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              socketPath.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path)
        else { exit(EXIT_CODE_TWO, err: "Invalid socket directory or path length: \(dir.path)") }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let fd = unsafe open(dir.appending(path: "manager.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            exit(EXIT_CODE_TWO, err: "Airframe is already running, or its socket directory is unavailable.")
        }
        // Keep fd open until process exit.
        if fm.fileExists(atPath: socketPath) {
            let item = try fm.attributesOfItem(atPath: socketPath)
            guard item[.type] as? FileAttributeType == .typeSocket,
                  (item[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
            else { exit(EXIT_CODE_TWO, err: "Refusing to replace \(socketPath)") }
            try fm.removeItem(atPath: socketPath)
        }
    } catch { exit(EXIT_CODE_TWO, err: "Cannot prepare Airframe socket: \(error.localizedDescription)") }
}

@MainActor private var serverListener: NWListener?

@MainActor
func startUnixSocketServer() {
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .unix(path: socketPath)
    let listener = Result { try NWListener(using: params) }.getOrDie()
    listener.newConnectionHandler = { connection in
        Task.startUnstructured {
            defer { connection.cancel() }
            connection.start(queue: .global())
            await newConnection(connection)
        }
    }
    serverListener = listener
    listener.stateUpdateHandler = { state in
        if case .failed(let error) = state {
            Task { @MainActor in
                terminationHandler?.beforeTermination()
                exit(EXIT_CODE_TWO, err: "Cannot listen on Airframe socket: \(error)")
            }
        }
    }
    listener.start(queue: .global())
}

private let serverVersionAndHash = "\(aeroSpaceAppVersion) \(gitHash)"

private func newConnection(_ connection: NWConnection) async { // todo add exit codes
    func answerToClient(exitCode: Int32, stdout: String = "", stderr: String = "") async {
        let ans = ServerAnswer(exitCode: exitCode, stdout: stdout, stderr: stderr, serverVersionAndHash: serverVersionAndHash)
        await answerToClient(ans)
    }
    func answerToClient(_ ans: ServerAnswer) async {
        _ = await connection.writeAtomic(ans)
    }

    guard let clientVersion = await connection.readUInt32().getIgnoringErrorsOrNil() else { return }
    // The server unconditionally answers with the only version it supports
    if await connection.writeUInt32(SOCKET_PROTOCOL_VERSION).error != nil { return }
    if clientVersion != SOCKET_PROTOCOL_VERSION { return }

    while true {
        guard let rawRequest = await connection.readNonAtomic().getOrNil(onFailure: { err in
            await answerToClient(exitCode: EXIT_CODE_TWO, stderr: "Error: \(err)")
        }) else { return }
        guard let request = await ClientRequest.decodeJson(rawRequest).getOrNil(onFailure: { err in
            let msg = """
                Can't parse request \(String(describing: String(data: rawRequest, encoding: .utf8)).singleQuoted).
                Error: \(err)
                """
            return await answerToClient(exitCode: EXIT_CODE_TWO, stderr: msg)
        }) else { continue }
        if let instance = request.instance, instance != (await DesktopState.shared.instance) {
            await answerToClient(exitCode: EXIT_CODE_TWO, stderr: "Airframe restarted. Refresh before sending this command.")
            continue
        }
        if let expected = request.expectedRevision, expected != (await DesktopState.shared.revision) {
            await answerToClient(exitCode: EXIT_CODE_TWO, stderr: "Desktop changed. Read a fresh snapshot first.")
            continue
        }
        if let verb = request.args.first, verb == "status" || verb == "snapshot" {
            if request.args == ["snapshot", "--restart", "--json"] {
                guard let layout = await DesktopState.shared.trialLayout(instance: request.instance),
                      let data = try? JSONEncoder().encode(layout) else {
                    await answerToClient(exitCode: EXIT_CODE_TWO, stderr: "Wait for the current drag or desk change to finish.")
                    continue
                }
                await answerToClient(exitCode: EXIT_CODE_ZERO, stdout: String(decoding: data, as: UTF8.self))
                continue
            }
            if verb == "snapshot", request.args.count == 4, request.args[1] == "--desk", request.args[3] == "--json" {
                guard let preview = await DesktopState.shared.deskPreview(request.args[2], instance: request.instance),
                      let data = try? JSONEncoder().encode(preview) else {
                    await answerToClient(exitCode: EXIT_CODE_TWO, stderr: "Desk preview unavailable. Wait for a confirmed snapshot.")
                    continue
                }
                await answerToClient(exitCode: EXIT_CODE_ZERO, stdout: String(decoding: data, as: UTF8.self))
                continue
            }
            guard request.args.count == 1 || request.args.dropFirst() == ["--json"] else {
                await answerToClient(exitCode: EXIT_CODE_TWO, stderr: "Usage: airframe \(verb) [--json]")
                continue
            }
            do {
                let value = try await DesktopState.shared.json(statusOnly: verb == "status")
                await answerToClient(exitCode: EXIT_CODE_ZERO, stdout: value)
            } catch {
                await answerToClient(exitCode: EXIT_CODE_TWO, stderr: error.localizedDescription)
            }
            continue
        }
        if serverArgs.isReadOnly && request.args.first != "subscribe" {
            await answerToClient(exitCode: EXIT_CODE_TWO, stderr: "Airframe is observing. Only status, snapshot and state-changed subscriptions are available.")
            continue
        }
        // Handle subscribe before parseCommand (subscribe doesn't have a Command impl)
        if request.args.first == "subscribe" {
            switch parseSubscribeCmdArgs(request.args.slice(1...).orDie()) {
                case .cmd(let subscribeArgs):
                    if serverArgs.isReadOnly && subscribeArgs.events != [.stateChanged] {
                        await answerToClient(exitCode: EXIT_CODE_TWO, stderr: "Only state-changed is available in observe mode.")
                        continue
                    }
                    await handleSubscribeAndWaitTillError(connection, subscribeArgs)
                    return
                case .help(let help): await answerToClient(exitCode: EXIT_CODE_ZERO, stdout: help)
                case .failure(let err): await answerToClient(exitCode: err.exitCode, stderr: err.msg)
            }
            continue
        }
        let parsedCmd = parseCommand(request.args)
        guard let token: RunSessionGuard = await .isServerEnabled(orIsEnableCommand: parsedCmd.cmdOrNil) else {
            await answerToClient(
                exitCode: EXIT_CODE_TWO,
                stderr: "\(aeroSpaceAppName) server is disabled and doesn't accept commands. " +
                    "You can use 'airframe enable on' to enable the server",
            )
            continue
        }
        switch parsedCmd {
            case .help(let help):
                await answerToClient(exitCode: EXIT_CODE_ZERO, stdout: help)
                continue
            case .failure(let err):
                await answerToClient(exitCode: err.exitCode, stderr: err.msg)
                continue
            case .cmd(let command):
                var answer: ServerAnswer =
                    await Result {
                        if command is ListModesCommand || command is ListMonitorsCommand ||
                            command is ListWorkspacesCommand || command is ListWindowsCommand || command is ConfigCommand ||
                            (command as? AgentTerminalCommand)?.args.reportsStatus == true ||
                            (command as? DeskCommand)?.args.action.val == .list {
                            return await executeRequest(command, request)
                        }
                        return try await runLightSession(.socketServer(command.args), token) {
                            await executeRequest(command, request)
                        }
                    }
                    .get { err in
                        ServerAnswer(
                            exitCode: command.args.failExitCode,
                            stderr: "Fail to await main thread. \(err.localizedDescription)",
                            serverVersionAndHash: serverVersionAndHash,
                        )
                    }
                if request.windowId == nil || request.workspace == nil {
                    answer.stderr += "\n\nAirframe client has sent incomplete JSON request. 'windowId' or/and 'workspace' fields are missing. Please forward your AEROSPACE_WINDOW_ID and AEROSPACE_WORKSPACE environment variables to these JSON fields. If the appropriate environment variables are empty, pass explicit 'null' in the JSON."
                }
                await answerToClient(answer)
                continue
        }
    }
}

@MainActor
private func executeRequest(_ command: any Command, _ request: ClientRequest) async -> ServerAnswer {
    if let expected = request.expectedRevision, !DesktopState.shared.matchesRevision(expected) {
        return ServerAnswer(exitCode: EXIT_CODE_TWO, stderr: "Desktop changed. Read a fresh snapshot first.",
                            serverVersionAndHash: serverVersionAndHash)
    }
    let env = CmdEnv(windowId: request.windowId.flattenOptional(), workspaceName: request.workspace.flattenOptional())
    let result = await command.run(env, CmdStdin(request.stdin))
    return ServerAnswer(
        exitCode: result.exitCode.rawValue,
        stdout: result.stdout.joined(separator: "\n"), stderr: result.stderr.joined(separator: "\n"),
        serverVersionAndHash: serverVersionAndHash
    )
}
