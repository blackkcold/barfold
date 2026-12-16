import BarFoldProtocol
import Darwin
import Foundation

struct CLI {
    private let arguments: [String]
    private var jsonOutput = false
    private var humanOutput = false
    private var noColor = false
    private var timeout: TimeInterval?
    private var invalidTimeout = false
    private var command: String?
    private var rest: [String] = []

    init(arguments: [String]) {
        self.arguments = arguments
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--json":
                jsonOutput = true
            case "--human":
                humanOutput = true
            case "--no-color":
                noColor = true
            case "--timeout":
                if index + 1 < arguments.count, let milliseconds = Double(arguments[index + 1]),
                   milliseconds.isFinite, milliseconds > 0, milliseconds <= Double(Int32.max) {
                    timeout = milliseconds / 1000
                    index += 1
                } else {
                    invalidTimeout = true
                }
            case "--version", "-v":
                command = "version"
            case "--help", "-h":
                command = "help"
            default:
                if command == nil {
                    command = argument
                } else {
                    rest.append(argument)
                }
            }
            index += 1
        }
        if !jsonOutput && !humanOutput {
            jsonOutput = isatty(STDOUT_FILENO) == 0
        }
    }

    func run() -> Int32 {
        guard !invalidTimeout else {
            return usageError("--timeout needs a positive number of milliseconds up to \(Int32.max)")
        }
        switch command {
        case nil, "help":
            printHelp()
            return 0
        case "version":
            print("barfold \(Self.version)")
            return 0
        case "launch":
            return launchCommand()
        case "wait":
            return waitCommand()
        case "doctor":
            return checkCommand(command: ControlCommand.doctor, render: renderDoctor)
        case "selftest":
            return checkCommand(command: ControlCommand.selfTest, render: renderDoctor)
        case "probe":
            return simpleCommand(ControlCommand.probe, render: renderProbe)
        case "status":
            return simpleCommand(ControlCommand.status, render: renderStatus)
        case "ping":
            return simpleCommand(ControlCommand.ping, render: nil)
        case "collapse":
            return simpleCommand(ControlCommand.collapse, render: renderStatus)
        case "expand":
            return simpleCommand(ControlCommand.expand, render: renderStatus)
        case "toggle":
            return simpleCommand(ControlCommand.toggle, render: renderStatus)
        case "settings":
            return settingsCommand()
        case "hotkey":
            return hotkeyCommand()
        case "engine":
            return engineCommand()
        case "items":
            return itemsCommand()
        case "layout":
            return layoutCommand()
        case "permissions":
            return permissionsCommand()
        case "logs":
            return logsCommand()
        case "hover":
            return hoverCommand()
        case "panel":
            return panelCommand()
        case "loginitem":
            return subcommandCommand(
                name: "loginitem",
                mapping: [
                    "status": ControlCommand.loginItemStatus,
                    "enable": ControlCommand.loginItemEnable,
                    "disable": ControlCommand.loginItemDisable,
                ]
            )
        case "update":
            return subcommandCommand(
                name: "update",
                mapping: [
                    "status": ControlCommand.updateStatus,
                    "check": ControlCommand.updateCheck,
                    "install": ControlCommand.updateInstall,
                ]
            )
        case "quit":
            return simpleCommand(ControlCommand.appQuit, render: nil)
        default:
            return usageError("unknown command: \(command ?? "")")
        }
    }

    // MARK: - Commands

    private func simpleCommand(_ command: String, render: ((JSONValue) -> Void)?) -> Int32 {
        let request = ControlRequest(command: command)
        return perform(request, render: render)
    }

    private func subcommandCommand(name: String, mapping: [String: String]) -> Int32 {
        guard let subcommand = rest.first, let command = mapping[subcommand] else {
            return usageError("\(name) needs one of: \(mapping.keys.sorted().joined(separator: ", "))")
        }
        return simpleCommand(command, render: nil)
    }

    private func checkCommand(command: String, render: (JSONValue) -> Void) -> Int32 {
        let request = ControlRequest(command: command)
        do {
            let data = try client().checkedData(request)
            guard let ok = data["ok"]?.boolValue else {
                throw ControlClientError.decode("Missing \(command) verdict")
            }
            if jsonOutput { printData(data) } else { render(data) }
            return ok ? 0 : 4
        } catch {
            return report(error)
        }
    }

    private func waitCommand() -> Int32 {
        guard let wanted = rest.first else {
            return usageError("wait needs collapsed or expanded")
        }
        let wantedCollapsed: Bool
        switch wanted.lowercased() {
        case "collapsed", "collapse", "true", "1": wantedCollapsed = true
        case "expanded", "expand", "false", "0": wantedCollapsed = false
        default: return usageError("wait needs collapsed or expanded")
        }

        let started = DispatchTime.now()
        let connection = client()
        do {
            while true {
                let data = try connection.checkedData(ControlRequest(command: ControlCommand.status))
                guard let collapsed = data["collapsed"]?.boolValue else {
                    throw ControlClientError.decode("Status did not include collapsed")
                }
                if collapsed == wantedCollapsed,
                   data["layoutSettled"]?.boolValue == true {
                    if jsonOutput {
                        printData(data)
                    } else {
                        let elapsed = (DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
                        print("\(wantedCollapsed ? "已收起" : "已展开") (\(elapsed)ms)")
                    }
                    return 0
                }
                try connection.pauseBeforePoll(0.1)
            }
        } catch {
            return report(error)
        }
    }

    private func awaitJob(_ jobID: String, verb: String, connection: ControlClient) throws -> Int32 {
        var lastMessage = ""
        while true {
            try connection.pauseBeforePoll(0.25)
            let poll = try connection.checkedData(ControlRequest(
                command: ControlCommand.itemsJob,
                arguments: .object(["id": .string(jobID)])
            ))
            guard let job = poll["job"], job["id"]?.stringValue == jobID,
                  let state = job["state"]?.stringValue, ["running", "done", "failed"].contains(state) else {
                throw ControlClientError.decode("Missing or mismatched job status")
            }
            if state == "done" {
                if jsonOutput {
                    printData(job)
                } else {
                    let completed = job["completed"]?.intValue ?? 0
                    let planned = job["planned"]?.intValue ?? 0
                    let ms = Int(job["durationMs"]?.doubleValue ?? 0)
                    print("\(verb)完成：\(completed)/\(planned) 个，\(ms)ms")
                }
                return 0
            }
            if state == "failed" {
                let message = job["error"]?["message"]?.stringValue ?? "\(verb)失败"
                printError(code: job["error"]?["code"]?.stringValue ?? "move_failed", message: message)
                return 4
            }
            if !jsonOutput, let message = job["message"]?.stringValue, message != lastMessage {
                lastMessage = message
                FileHandle.standardError.write(Data("… \(message)\n".utf8))
            }
        }
    }

    private func panelCommand() -> Int32 {
        switch rest.first {
        case "present":
            return simpleCommand(ControlCommand.panelPresent, render: nil)
        case "close":
            return simpleCommand(ControlCommand.panelClose, render: nil)
        case "items":
            // Reading advertised AX actions is bounded per item; allow the
            // cold path a little more room than the default 3 s.
            return perform(
                ControlRequest(command: ControlCommand.panelItems),
                render: renderPanelItems,
                defaultTimeout: 10
            )
        case "hold":
            return perform(
                ControlRequest(command: ControlCommand.panelHold),
                render: renderPanelHold
            )
        case "activate":
            return panelActivateCommand()
        case "action":
            guard rest.count == 1 || (rest.count == 3 && rest[1] == "--id"
                  && !rest[2].isEmpty && !rest[2].hasPrefix("--")) else {
                return usageError("panel action accepts [--id <requestID>]")
            }
            let request = ControlRequest(
                command: ControlCommand.panelAction,
                arguments: rest.count == 3 ? .object(["id": .string(rest[2])]) : nil
            )
            return perform(request, render: renderPanelAction)
        default:
            return usageError("panel needs present, close, items, hold, activate, or action")
        }
    }

    /// Starts one real AX action through the app's production activation path
    /// and waits for it to be classified. Observation continues in the app
    /// after this command returns.
    private func panelActivateCommand() -> Int32 {
        guard rest.count >= 2, !rest[1].hasPrefix("--") else {
            return usageError("panel activate needs an item id from panel items")
        }
        let itemID = rest[1]
        var intent = "press"
        var cursor = 2
        while cursor < rest.count {
            switch rest[cursor] {
            case "--intent":
                guard cursor + 1 < rest.count else {
                    return usageError("--intent needs press or showMenu")
                }
                intent = rest[cursor + 1]
                cursor += 2
            default:
                return usageError("unknown option \(rest[cursor])")
            }
        }
        guard intent == "press" || intent == "showMenu" else {
            return usageError("--intent must be press or showMenu")
        }
        let request = ControlRequest(
            command: ControlCommand.panelActivate,
            arguments: .object([
                "item": .string(itemID),
                "intent": .string(intent),
            ])
        )
        do {
            let connection = client(defaultTimeout: 15)
            func matches(_ data: JSONValue) -> Bool {
                data["id"]?.stringValue == request.id && data["itemID"]?.stringValue == itemID
                    && data["intent"]?.stringValue == intent
            }
            var data = try connection.checkedData(request)
            guard matches(data), let started = data["started"]?.boolValue else {
                throw ControlClientError.decode("Missing or mismatched panel activation")
            }
            if started {
                // Only poll the original action. Never reissue panel.activate.
                repeat {
                    try connection.pauseBeforePoll(0.05)
                    data = try connection.checkedData(ControlRequest(
                        command: ControlCommand.panelAction,
                        arguments: .object(["id": .string(request.id)])
                    ))
                    guard matches(data) else {
                        throw ControlClientError.decode("Missing or mismatched panel action record")
                    }
                } while data["state"]?.stringValue == "running"
                guard data["state"]?.stringValue == "done" else {
                    throw ControlClientError.decode("Invalid panel action state")
                }
            }
            guard let result = data["result"], let refused = result["refused"]?.boolValue,
                  refused || (result["intent"]?.stringValue == intent
                    && ["sent", "maybeSent", "notSent"].contains(result["send"]?.stringValue ?? "")) else {
                throw ControlClientError.decode("Incomplete panel action result")
            }
            return printPanelActivationResult(result)
        } catch {
            return report(error)
        }
    }

    /// Prints the structured send result and maps it to an exit code:
    /// `sent`/`maybeSent` exit 0; a refusal or `notSent` exit 4.
    private func printPanelActivationResult(_ result: JSONValue) -> Int32 {
        if jsonOutput {
            printData(result)
        } else {
            renderPanelActivationResult(result)
        }
        if result["refused"]?.boolValue == true { return 4 }
        return result["send"]?.stringValue == "notSent" ? 4 : 0
    }

    private func settingsCommand() -> Int32 {
        guard let subcommand = rest.first else {
            return usageError("settings needs get or set")
        }
        switch subcommand {
        case "get":
            return perform(ControlRequest(command: ControlCommand.settingsGet), render: renderSettings)
        case "open":
            var tab: String?
            if let index = rest.firstIndex(of: "--tab"), index + 1 < rest.count {
                tab = rest[index + 1]
            }
            let request = ControlRequest(
                command: ControlCommand.appSettings,
                arguments: tab.map { .object(["tab": .string($0)]) }
            )
            return perform(request, render: nil)
        case "set":
            let pairs = rest.dropFirst()
            guard !pairs.isEmpty else {
                return usageError("settings set needs key=value pairs")
            }
            var patch: [String: JSONValue] = [:]
            for pair in pairs {
                guard let separator = pair.firstIndex(of: "=") else {
                    return usageError("expected key=value, got '\(pair)'")
                }
                let key = String(pair[..<separator])
                let rawValue = String(pair[pair.index(after: separator)...])
                if key == "hotkey" {
                    if rawValue.isEmpty || rawValue.lowercased() == "none" {
                        patch[key] = .null
                    } else if let combo = KeyCombo.parse(rawValue) {
                        patch[key] = .object([
                            "keyCode": .number(Double(combo.keyCode)),
                            "modifiers": .number(Double(combo.modifiers)),
                        ])
                    } else {
                        return usageError("invalid hotkey '\(rawValue)'")
                    }
                    continue
                }
                if rawValue.lowercased() == "true" {
                    patch[key] = .bool(true)
                } else if rawValue.lowercased() == "false" {
                    patch[key] = .bool(false)
                } else if let number = Double(rawValue) {
                    patch[key] = .number(number)
                } else {
                    patch[key] = .string(rawValue)
                }
            }
            let request = ControlRequest(
                command: ControlCommand.settingsSet,
                arguments: .object(["patch": .object(patch)])
            )
            return perform(request, render: { data in
                self.renderSettings(data["settings"] ?? data)
            })
        default:
            return usageError("settings needs get or set")
        }
    }

    private func hotkeyCommand() -> Int32 {
        guard let subcommand = rest.first else {
            return usageError("hotkey needs get, set, or clear")
        }
        switch subcommand {
        case "get":
            return perform(ControlRequest(command: ControlCommand.hotkeyGet), render: renderHotkey)
        case "set":
            let raw = rest.dropFirst().joined(separator: " ")
            guard let combo = KeyCombo.parse(raw) else {
                return usageError("invalid hotkey '\(raw)'")
            }
            let request = ControlRequest(
                command: ControlCommand.hotkeySet,
                arguments: .object([
                    "hotkey": .object([
                        "keyCode": .number(Double(combo.keyCode)),
                        "modifiers": .number(Double(combo.modifiers)),
                    ]),
                ])
            )
            return perform(request, render: renderHotkey)
        case "clear":
            let request = ControlRequest(
                command: ControlCommand.hotkeySet,
                arguments: .object(["hotkey": .null])
            )
            return perform(request, render: renderHotkey)
        default:
            return usageError("hotkey needs get, set, or clear")
        }
    }

    private func engineCommand() -> Int32 {
        guard let subcommand = rest.first else {
            return usageError("engine needs list or select")
        }
        switch subcommand {
        case "list":
            return perform(ControlRequest(command: ControlCommand.engineList), render: renderEngine)
        case "select":
            guard let name = rest.dropFirst().first else {
                return usageError("engine select needs auto, lengthSpacer, or unsupported")
            }
            let request = ControlRequest(
                command: ControlCommand.engineSelect,
                arguments: .object(["engine": .string(name)])
            )
            return perform(request, render: nil)
        default:
            return usageError("engine needs list or select")
        }
    }

    private func hoverCommand() -> Int32 {
        guard rest.first == "simulate" else {
            return usageError("hover needs simulate")
        }
        var duration = 400
        if let index = rest.firstIndex(of: "--duration"),
           index + 1 < rest.count,
           let value = Int(rest[index + 1]) {
            duration = max(0, min(5000, value))
        }
        let request = ControlRequest(
            command: ControlCommand.hoverSimulate,
            arguments: .object(["durationMs": .number(Double(duration))])
        )
        return perform(request, render: renderStatus)
    }

    private func itemsCommand() -> Int32 {
        guard let subcommand = rest.first else {
            return usageError("items needs list or move")
        }
        switch subcommand {
        case "list":
            return perform(ControlRequest(command: ControlCommand.itemsList), render: renderItems)
        case "move":
            return itemsMoveCommand()
        case "undo":
            return itemsUndoCommand()
        case "job":
            return perform(ControlRequest(command: ControlCommand.itemsJob), render: nil)
        default:
            return usageError("items needs list or move")
        }
    }

    private func itemsUndoCommand() -> Int32 {
        performJob(ControlRequest(command: ControlCommand.itemsUndo), verb: "撤销")
    }

    /// Starts a move and polls the job. The drag takes about a second, and a cold
    /// scan can take longer, so the CLI waits instead of blocking the app.
    private func itemsMoveCommand() -> Int32 {
        guard rest.count >= 2 else {
            return usageError("items move needs an item id")
        }
        var ids: [String] = []
        var cursor = 1
        while cursor < rest.count, !rest[cursor].hasPrefix("--") {
            ids.append(rest[cursor])
            cursor += 1
        }
        guard !ids.isEmpty else {
            return usageError("items move needs at least one item id")
        }
        var group = "hidden"
        var index = 0
        var before: String?
        while cursor < rest.count {
            switch rest[cursor] {
            case "--group":
                guard cursor + 1 < rest.count else { return usageError("--group needs visible or hidden") }
                group = rest[cursor + 1]
                cursor += 2
            case "--index":
                guard cursor + 1 < rest.count, let value = Int(rest[cursor + 1]) else {
                    return usageError("--index needs a number")
                }
                index = max(0, value)
                cursor += 2
            case "--before":
                guard cursor + 1 < rest.count else { return usageError("--before needs an item id") }
                before = rest[cursor + 1]
                cursor += 2
            default:
                return usageError("unknown option \(rest[cursor])")
            }
        }
        guard group == "visible" || group == "hidden" else {
            return usageError("--group must be visible or hidden")
        }

        let request = ControlRequest(
            command: ControlCommand.itemsMove,
            arguments: .object([
                "ids": .array(ids.map { .string($0) }),
                "group": .string(group),
                "index": .number(Double(index)),
                "before": before.map { .string($0) } ?? .null,
            ])
        )
        return performJob(request, verb: "移动")
    }

    private func performJob(_ request: ControlRequest, verb: String) -> Int32 {
        let connection = client(defaultTimeout: 45)
        do {
            let data = try connection.checkedData(request)
            guard let jobID = data["job"]?["id"]?.stringValue, !jobID.isEmpty else {
                throw ControlClientError.decode("\(request.command) did not return a job")
            }
            return try awaitJob(jobID, verb: verb, connection: connection)
        } catch {
            return report(error)
        }
    }

    private func layoutCommand() -> Int32 {
        guard let subcommand = rest.first else {
            return usageError("layout needs get or snapshot")
        }
        switch subcommand {
        case "get":
            return perform(ControlRequest(command: ControlCommand.layoutGet), render: renderLayout)
        case "snapshot":
            return perform(ControlRequest(command: ControlCommand.layoutSnapshot), render: renderLayout)
        default:
            return usageError("layout needs get or snapshot")
        }
    }

    private func permissionsCommand() -> Int32 {
        guard rest.isEmpty || rest.first == "status" else {
            return usageError("permissions needs status")
        }
        return perform(ControlRequest(command: ControlCommand.permissionsStatus), render: renderPermissions)
    }

    private func logsCommand() -> Int32 {        guard let subcommand = rest.first, subcommand == "tail" else {
            return usageError("logs needs tail")
        }
        var lineCount = 50
        if let index = rest.firstIndex(of: "-n"), index + 1 < rest.count, let value = Int(rest[index + 1]) {
            lineCount = value
        }
        let request = ControlRequest(
            command: ControlCommand.logsTail,
            arguments: .object(["lines": .number(Double(lineCount))])
        )
        return perform(request, render: { data in
            for line in data["lines"]?.arrayValue ?? [] {
                print(line.stringValue ?? line.compactDescription)
            }
        })
    }

    private func launchCommand() -> Int32 {
        guard let app = findAppBundle() else {
            printError(code: "app_unavailable", message: "BarFold.app was not found. Set BARFOLD_APP_PATH or install it in /Applications.")
            return 3
        }
        if (try? client().send(ControlRequest(command: ControlCommand.ping))) != nil {
            return simpleCommand(ControlCommand.status, render: renderStatus)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", app.path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            printError(code: "app_unavailable", message: "could not launch \(app.path): \(error.localizedDescription)")
            return 3
        }
        guard process.terminationStatus == 0 else {
            printError(code: "app_unavailable", message: "open exited \(process.terminationStatus)")
            return 3
        }

        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            if (try? client().send(ControlRequest(command: ControlCommand.ping))) != nil {
                return simpleCommand(ControlCommand.status, render: renderStatus)
            }
            usleep(150_000)
        }
        printError(code: "app_unavailable", message: "BarFold did not open its control socket within 6s")
        return 3
    }

    // MARK: - Plumbing

    /// The packaged helper follows its own bundle, not the working directory
    /// or a separately installed copy. SwiftPM builds use the checkout's file.
    private static var version: String {
        guard let executable = Bundle.main.executableURL else { return "unknown" }
        var directory = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        let file: URL
        if directory.lastPathComponent == "Helpers" {
            file = directory.deletingLastPathComponent().appendingPathComponent("Resources/version.txt")
        } else {
            while directory.lastPathComponent != ".build", directory.path != "/" {
                directory.deleteLastPathComponent()
            }
            guard directory.lastPathComponent == ".build" else { return "unknown" }
            file = directory.deletingLastPathComponent().appendingPathComponent("version.txt")
        }
        guard let value = try? String(contentsOf: file, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return "unknown" }
        return value
    }

    private func client(defaultTimeout: TimeInterval = 3) -> ControlClient {
        ControlClient(timeout: timeout ?? defaultTimeout)
    }

    private func report(_ error: Error) -> Int32 {
        let code: String
        switch error {
        case let failure as ControlError:
            printError(code: failure.code, message: failure.message)
            return exitCode(for: failure.code)
        case ControlClientError.appUnavailable: code = ControlErrorCode.appUnavailable
        case ControlClientError.timeout: code = ControlErrorCode.timeout
        default: code = ControlErrorCode.internalError
        }
        printError(code: code, message: error.localizedDescription)
        return exitCode(for: code)
    }

    private func perform(
        _ request: ControlRequest,
        render: ((JSONValue) -> Void)?,
        defaultTimeout: TimeInterval = 3
    ) -> Int32 {
        do {
            let data = try client(defaultTimeout: defaultTimeout).checkedData(request)
            if jsonOutput {
                printData(data)
            } else if let render {
                render(data)
            } else if request.command == ControlCommand.appQuit {
                print("BarFold 正在退出")
            } else {
                print(data.compactDescription)
            }
            return 0
        } catch {
            return report(error)
        }
    }

    private func printData(_ data: JSONValue) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let encoded = try? encoder.encode(data),
           let text = String(data: encoded, encoding: .utf8) {
            print(text)
        } else {
            print(data.compactDescription)
        }
    }

    private func printError(code: String, message: String) {
        if jsonOutput {
            let payload: JSONValue = .object([
                "ok": .bool(false),
                "error": .object([
                    "code": .string(code),
                    "message": .string(message),
                ]),
            ])
            printData(payload)
        } else {
            let text = "barfold: \(message)"
            FileHandle.standardError.write(Data((text + "\n").utf8))
        }
    }

    private func usageError(_ message: String) -> Int32 {
        printError(code: "usage", message: message)
        return 2
    }

    private func exitCode(for code: String?) -> Int32 {
        switch code {
        case ControlErrorCode.appUnavailable:
            return 3
        case ControlErrorCode.usage, ControlErrorCode.invalidArgument:
            return 2
        case ControlErrorCode.timeout:
            return 5
        default:
            return 4
        }
    }

    private func findAppBundle() -> URL? {
        if let raw = ProcessInfo.processInfo.environment["BARFOLD_APP_PATH"],
           !raw.isEmpty {
            let url = URL(fileURLWithPath: raw)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }

        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        var candidate = executable
        for _ in 0..<5 {
            candidate = candidate.deletingLastPathComponent()
            if candidate.pathExtension == "app",
               FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = [
            "/Applications/BarFold.app",
            "\(home)/Applications/BarFold.app",
        ]
        return paths.first(where: { FileManager.default.fileExists(atPath: $0) }).map { URL(fileURLWithPath: $0) }
    }

    // MARK: - Human rendering

    private func renderStatus(_ data: JSONValue) {
        let collapsed = data["collapsed"]?.boolValue ?? false
        let state = collapsed ? "已收起" : "已展开"
        let engine = data["engine"]?.stringValue ?? "?"
        let available = data["engineAvailable"]?.boolValue ?? false
        let version = data["version"]?.stringValue ?? "?"
        let pid = data["pid"]?.intValue ?? 0

        print("BarFold \(version)  pid \(pid)")
        print("状态    \(state)")
        print("引擎    \(engine) \(available ? "" : "(不可用)")")

        if let frame = data["toggleFrame"]?.objectValue {
            let onScreen = data["toggleOnScreen"]?.boolValue ?? false
            print("箭头    x=\(int(frame["x"])) y=\(int(frame["y"])) w=\(int(frame["width"])) h=\(int(frame["height"]))  on-screen=\(onScreen ? "yes" : "no")")
        }
        print("分隔符  length=\(int(data["separatorLength"]))")
        if let screens = data["screens"]?.arrayValue {
            let names = screens.compactMap { screen -> String? in
                guard let name = screen["name"]?.stringValue,
                      let frame = screen["frame"]?.objectValue else { return nil }
                return "\(name) \(int(frame["width"]))×\(int(frame["height"]))"
            }
            print("屏幕    \(names.joined(separator: ", "))")
        }
        if let managers = data["otherManagers"]?.arrayValue, !managers.isEmpty {
            print(colorize("注意    其他菜单栏工具正在运行: \(managers.compactMap(\.stringValue).joined(separator: ", "))", "33"))
        }
        if let settings = data["settings"]?.objectValue {
            print("触发    hover=\(settings["hoverEnabled"]?.boolValue == true ? "on" : "off") delay=\(settings["hoverDelay"]?.doubleValue ?? 0)s  hotkey=\(settings["hotkey"]?.stringValue ?? "none")")
        }
    }

    private func renderProbe(_ data: JSONValue) {
        renderStatus(data)
        print("探针    statusWindows=\(int(data["statusWindowCount"])) visible=\(int(data["visibleStatusWindowCount"])) menuOpen=\(data["menuOpen"]?.boolValue == true ? "yes" : "no")")
        if let canary = data["canaryOnScreen"]?.boolValue {
            print("Canary  on-screen=\(canary ? "yes" : "no")")
        }
        if let verification = data["engineVerification"]?.objectValue,
           let checks = verification["checks"]?.arrayValue {
            print("引擎校验")
            for check in checks {
                let status = check["status"]?.stringValue ?? "?"
                print("  \(symbol(for: status)) \(check["name"]?.stringValue ?? "?")  \(check["detail"]?.stringValue ?? "")")
            }
        }
    }

    private func renderDoctor(_ data: JSONValue) {
        guard let checks = data["checks"]?.arrayValue else {
            printData(data)
            return
        }
        for check in checks {
            let status = check["status"]?.stringValue ?? "?"
            print("\(symbol(for: status)) \(check["name"]?.stringValue ?? "?")  \(check["detail"]?.stringValue ?? "")")
        }
        let ok = data["ok"]?.boolValue ?? false
        print(ok ? colorize("全部通过", "32") : colorize("存在问题", "31"))
    }

    private func renderItems(_ data: JSONValue) {
        let items = data["items"]?.arrayValue ?? []
        let managed = items.filter { $0["managed"]?.boolValue == true }
        let system = items.filter { $0["kind"]?.stringValue == "system" }
        let trusted = data["axTrusted"]?.boolValue ?? false
        let collapsed = data["collapsed"]?.boolValue ?? false
        let arrow = data["arrowMinX"]?.doubleValue.map { String(format: "%.0f", $0) } ?? "?"

        print("菜单栏图标  可管理 \(managed.count) / 系统 \(system.count)  AX=\(trusted ? "已授权" : "未授权")  收起=\(collapsed ? "是" : "否")  箭头 x=\(arrow)")

        guard trusted else {
            print(colorize("  需要辅助功能权限才能按 App 列出图标；用 ⌘ 拖动图标仍然可用。", "33"))
            return
        }

        for group in ["visible", "hidden"] {
            let members = managed
                .filter { $0["group"]?.stringValue == group }
                .sorted { ($0["index"]?.intValue ?? 0) < ($1["index"]?.intValue ?? 0) }
            let title = group == "visible" ? "收起时仍显示" : "收起时隐藏"
            print("\n\(title) (\(members.count))")
            if members.isEmpty {
                print("  —")
                continue
            }
            for item in members {
                let index = item["index"]?.intValue ?? 0
                let name = item["appName"]?.stringValue ?? "?"
                let title = item["title"]?.stringValue ?? ""
                let detail = item["detail"]?.stringValue ?? ""
                let suffix = title.isEmpty ? (detail.isEmpty ? "" : "  \(detail)") : "  \(title)"
                print("  \(index)  \(name)\(suffix)    [\(item["id"]?.stringValue ?? "?")]")
            }
        }

        if !system.isEmpty {
            print("\n系统菜单栏 (\(system.count))")
            for item in system.sorted(by: { ($0["x"]?.doubleValue ?? 0) < ($1["x"]?.doubleValue ?? 0) }) {
                let group = item["observedGroup"]?.stringValue == "visible" ? "显示" : "隐藏"
                print("  \(group)  \(item["appName"]?.stringValue ?? "?")  x=\(int(item["x"]))")
            }
        }
    }

    private func renderLayout(_ data: JSONValue) {
        let layout = data["layout"]?.objectValue ?? data.objectValue ?? [:]
        let path = layout["path"]?.stringValue ?? "?"
        let visible = layout["visible"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let hidden = layout["hidden"]?.arrayValue?.compactMap(\.stringValue) ?? []
        print("布局文件  \(path)")
        print("收起时仍显示 (\(visible.count))")
        for id in visible { print("  \(id)") }
        print("收起时隐藏 (\(hidden.count))")
        for id in hidden { print("  \(id)") }
        if let error = layout["error"]?.stringValue, !error.isEmpty {
            print(colorize(error, "33"))
        }
        if layout["compatible"]?.boolValue == false {
            print(colorize("布局版本不兼容，已忽略。", "33"))
        }
    }

    private func renderPermissions(_ data: JSONValue) {
        let trusted = data["axTrusted"]?.boolValue ?? false
        print("辅助功能  \(trusted ? "已授权" : "未授权")")
        print("核心折叠  \(data["coreRequiresAccessibility"]?.boolValue == true ? "需要权限" : "零权限")")
        print("图标管理  \(data["itemManagementRequiresAccessibility"]?.boolValue == true ? "需要辅助功能" : "不需要")")
        if let detail = data["detail"]?.stringValue { print(detail) }
    }

    private func renderPanelItems(_ data: JSONValue) {
        let items = data["items"]?.arrayValue ?? []
        let counts = data["counts"]?.objectValue
        print("面板条目  共 \(items.count)  可操作 \(int(counts?["actionable"]))  禁用 \(int(counts?["disabled"]))  surfaceHold=\(data["surfaceHold"]?.stringValue ?? "none")")
        for item in items {
            let state = item["actionable"]?.boolValue == true ? "可操作" : "禁用"
            let actions = item["advertisedActions"]?.arrayValue?
                .compactMap(\.stringValue)
                .joined(separator: ",") ?? "?"
            let reason = item["reason"]?.stringValue.map { "  reason=\($0)" } ?? ""
            print("  \(state)  \(item["name"]?.stringValue ?? "?")  [\(item["id"]?.stringValue ?? "?")]  \(actions)\(reason)")
        }
    }

    private func renderPanelHold(_ data: JSONValue) {
        print("surfaceHold = \(data["state"]?.stringValue ?? "?")")
        if let target = data["target"]?.objectValue {
            print("target = \(target["bundleID"]?.stringValue ?? "?")  pid \(target["pid"]?.intValue ?? 0)")
        }
        print("canDeclareClosed = \(data["canDeclareClosed"]?.boolValue == true ? "yes" : "no")")
    }

    private func renderPanelAction(_ data: JSONValue) {
        if let result = data["result"] {
            renderPanelActivationResult(result)
            return
        }
        print("state = \(data["state"]?.stringValue ?? "?")")
    }

    private func renderPanelActivationResult(_ result: JSONValue) {
        if result["refused"]?.boolValue == true {
            print("拒绝  \(result["code"]?.stringValue ?? "?")  \(result["message"]?.stringValue ?? "")")
            return
        }
        let hold = result["surfaceHold"]?.boolValue == true ? "pendingUnproven" : "none"
        print("动作  \(result["intent"]?.stringValue ?? "?") → \(result["action"]?.stringValue ?? "?")")
        print("发送  \(result["send"]?.stringValue ?? "?")  surfaceHold=\(hold)")
        if let code = result["code"]?.stringValue {
            print("错误  \(code)  \(result["message"]?.stringValue ?? "")")
        }
    }

    private func renderSettings(_ data: JSONValue) {
        guard let object = data.objectValue else {
            printData(data)
            return
        }
        for key in object.keys.sorted() {
            print("\(key) = \(object[key]?.compactDescription ?? "null")")
        }
    }

    private func renderHotkey(_ data: JSONValue) {
        print("hotkey = \(data["hotkey"]?.stringValue ?? "none")")
        if let keyCode = data["keyCode"]?.intValue, let modifiers = data["modifiers"]?.intValue {
            print("keyCode = \(keyCode)  modifiers = \(modifiers)")
        }
    }

    private func renderEngine(_ data: JSONValue) {
        print("current = \(data["current"]?.stringValue ?? "?")")
        if let available = data["available"]?.arrayValue {
            for engine in available {
                print("- \(engine["name"]?.stringValue ?? "?") available=\(engine["available"]?.boolValue == true ? "yes" : "no")")
            }
        }
        print("override = \(data["override"]?.stringValue ?? "auto")")
    }

    private func symbol(for status: String) -> String {
        switch status {
        case "pass": return colorize("✓", "32")
        case "warn": return colorize("!", "33")
        default: return colorize("✗", "31")
        }
    }

    private func colorize(_ text: String, _ code: String) -> String {
        guard !noColor, isatty(STDOUT_FILENO) == 1 else { return text }
        return "\u{001B}[\(code)m\(text)\u{001B}[0m"
    }

    private func int(_ value: JSONValue?) -> Int {
        value?.intValue ?? 0
    }

    private func printHelp() {
        print("""
        barfold — BarFold 控制接口

        用法:
          barfold status [--json|--human]
          barfold collapse | expand | toggle
          barfold wait collapsed|expanded [--timeout 2000]
          barfold probe
          barfold doctor
          barfold selftest
          barfold settings get
          barfold settings open
          barfold settings set hoverEnabled=false hoverDelay=0.3
          barfold hotkey get | set <combo> | clear
          barfold hover simulate --duration 400
          barfold panel present | close
          barfold panel items
          barfold panel hold
          barfold panel activate <itemID> [--intent press|showMenu]
            activate 会向真实目标应用发送一次真实 AX 动作，可能打开真实的菜单或窗口。
          barfold panel action [--id <requestID>]
          barfold engine list | select <auto|lengthSpacer|unsupported>
          barfold items list [--json]
          barfold items move <id...> --group visible|hidden [--before <id>] [--index N]
          barfold layout get | snapshot
          barfold permissions status
          barfold loginitem status | enable | disable
          barfold update status | check | install
          barfold logs tail [-n 50]
          barfold launch | quit
          barfold --version

        退出码: 0 成功, 2 用法错误, 3 应用未运行, 4 应用错误, 5 超时
        """)
    }
}

exit(CLI(arguments: Array(CommandLine.arguments.dropFirst())).run())
