import Foundation

// The command line: `Awake.app/Contents/MacOS/Awake on --for 4h`. It sends the command to the running app as a
// distributed notification, which only programs of this user can post, and reads the answer from the state file.

enum Command: Equatable {
    /// Nil seconds: the default duration.
    case on(seconds: Int?)
    case off
    case toggle
    /// Allow renewals: keep awake while agents work.
    case agents
    /// Keep awake for `renewalDuration` more. Ignored unless `agents` is on.
    case renew
    case status(json: Bool)

    /// Nil if the arguments are not a command.
    init?(_ arguments: [String]) {
        switch arguments.first {
        case "on" where arguments.count == 1: self = .on(seconds: nil)
        case "on" where arguments.count == 3 && arguments[1] == "--for":
            guard let seconds = parseDuration(arguments[2]) else { return nil }
            self = .on(seconds: seconds)
        case "off" where arguments.count == 1: self = .off
        case "toggle" where arguments.count == 1: self = .toggle
        case "agents" where arguments.count == 1: self = .agents
        case "renew" where arguments.count == 1: self = .renew
        case "status" where arguments.count == 1: self = .status(json: false)
        case "status" where arguments == ["status", "--json"]: self = .status(json: true)
        default: return nil
        }
    }

    static let names = ["on", "off", "toggle", "agents", "renew", "status", "help"]
    static let usage = """
        usage: Awake on [--for 90s|30m|4h]   keep awake (at most 12h)
               Awake off | toggle
               Awake agents                  keep awake while something runs `Awake renew` (5 min each)
               Awake status [--json]
        """
}

/// "90s", "30m" or "4h" in seconds.
func parseDuration(_ text: String) -> Int? {
    let units: [Character: Int] = ["s": 1, "m": 60, "h": 3600]
    guard let unit = text.last.flatMap({ units[$0] }), let count = Int(text.dropLast()), count > 0,
          count <= maxDuration else { return nil }
    return min(count * unit, maxDuration)
}

/// What the app tells other programs, in `stateFile`. Dates are in seconds since 1970.
struct SharedState: Codable, Equatable {
    var pid: Int32
    var active = false
    var until: Double?
    /// Only renewals keep the Mac awake now.
    var onlyAgents = false
    /// Renewals are allowed.
    var agents = false
    /// Why the last command was refused, or why Awake stopped by itself.
    var reason: String?
    /// The last command answered.
    var request: String?
}

enum Remote {
    static let notification = Notification.Name("com.ofirgall.awake.command")

    static var stateFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Awake/state.json")
    }

    static func write(_ state: SharedState) {
        let folder = stateFile.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? JSONEncoder().encode(state).write(to: stateFile, options: .atomic)
    }

    /// We quit.
    static func clear() {
        try? FileManager.default.removeItem(at: stateFile)
    }

    /// The state of the running app, nil if it does not run.
    static func read() -> SharedState? {
        guard let data = try? Data(contentsOf: stateFile),
              let state = try? JSONDecoder().decode(SharedState.self, from: data), isAwake(state.pid)
        else { return nil }
        return state
    }

    /// A crash leaves the file behind, and another program may have the pid by now.
    private static func isAwake(_ pid: Int32) -> Bool {
        var path = [CChar](repeating: 0, count: 4096)
        let length = Int(proc_pidpath(pid, &path, UInt32(path.count)))
        guard length > 0 else { return false }
        return String(decoding: path.prefix(length).map(UInt8.init(bitPattern:)), as: UTF8.self)
            .hasSuffix("/Contents/MacOS/Awake")
    }

    /// Runs one command and returns the exit code.
    static func run(_ arguments: [String]) -> Int32 {
        guard let command = Command(arguments) else {
            print(Command.usage)
            return arguments == ["help"] ? 0 : 2
        }
        var state = read()
        switch command {
        case .status(let json):
            report(state, json: json)
            return 0
        case .off where state == nil:
            print("Off")
            return 0
        case .renew where state == nil:
            return fail("Awake is not running")
        default: break
        }
        if state == nil {
            openApp()
            state = wait(10) { $0 }
            guard state != nil else { return fail("Awake did not start") }
        }
        let request = UUID().uuidString
        DistributedNotificationCenter.default().postNotificationName(
            notification, object: ([request] + arguments).joined(separator: " "), userInfo: nil, deliverImmediately: true)
        guard let answer = wait(5, for: { $0?.request == request ? $0 : nil }) else {
            return fail("Awake did not answer")
        }
        let wanted = switch command {
        case .off, .toggle: true
        case .agents: answer.agents
        default: answer.active && answer.reason == nil
        }
        if !wanted || (command == .toggle && !answer.active && answer.reason != nil) {
            return fail(answer.reason ?? "Awake is off")
        }
        report(answer, json: false)
        return 0
    }

    /// The app reads the command, nil if it is not for it.
    static func parse(_ message: String) -> (request: String, command: Command)? {
        let parts = message.split(separator: " ").map(String.init)
        guard parts.count > 1, let command = Command(Array(parts.dropFirst())) else { return nil }
        return (parts[0], command)
    }

    private static func openApp() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-g", Bundle.main.bundlePath]
        try? process.run()
        process.waitUntilExit()
    }

    private static func wait(_ seconds: Double, for answer: (SharedState?) -> SharedState?) -> SharedState? {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline {
            if let state = answer(read()) { return state }
            usleep(50_000)
        }
        return nil
    }

    private static func report(_ state: SharedState?, json: Bool) {
        if json {
            let data = state.flatMap { try? JSONEncoder().encode($0) }
            print(data.map { String(decoding: $0, as: UTF8.self) } ?? "{}")
        } else {
            print(statusLine(active: state?.active ?? false,
                             secondsLeft: state?.until.map { $0 - Date().timeIntervalSince1970 },
                             agents: state?.agents ?? false, onlyAgents: state?.onlyAgents ?? false))
        }
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 1
    }
}
