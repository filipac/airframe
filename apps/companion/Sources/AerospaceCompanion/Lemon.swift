import Foundation

/// Output of `lemon-money --json`: this month's interview earnings.
struct LemonSummary: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        var when: String
        var title: String
        var hours: Double
        var amount: Double
        /// Google Meet link of the calendar event, when it has one.
        var meet: String?
        var id: String { when + title }

        /// The Meet link with a Google account preselected, so it opens signed in as the right user.
        func meetURL(authUser: String?) -> URL? {
            guard let meet, var components = URLComponents(string: meet) else { return nil }
            if let authUser, !authUser.isEmpty {
                components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "authuser", value: authUser)]
            }
            return components.url
        }
    }

    struct Section: Codable, Equatable {
        var hours: Double
        var amount: Double
        var items: [Item]
    }

    var month: String
    var rate: Double?
    var logged: Section
    /// Interviews that already happened but are not logged on lemon.io yet.
    var notLoggedYet: Section?
    var upcoming: Section
    var total: Double

    enum CodingKeys: String, CodingKey {
        case month, rate, logged, upcoming, total
        case notLoggedYet = "not_logged_yet"
    }

    /// "2026-11" → "November 2026".
    var monthTitle: String {
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM"
        parser.locale = Locale(identifier: "en_US_POSIX")
        guard let date = parser.date(from: month) else { return month }
        let printer = DateFormatter()
        printer.dateFormat = "MMMM yyyy"
        printer.locale = Locale(identifier: "en_US")
        return printer.string(from: date)
    }

    var totalHours: Double { logged.hours + (notLoggedYet?.hours ?? 0) + upcoming.hours }
}

enum LemonMoney {
    /// Where the command lives, or nil when it is not installed (the widget then stays hidden).
    static let binary: String? = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var dirs = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        dirs += (CompanionRuntime.current.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return dirs.map { $0 + "/lemon-money" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// Runs the command (it takes a couple of seconds: it talks to lemon.io and the calendar).
    /// Returns the raw JSON too, so the caller can cache it.
    static func fetch() -> (summary: LemonSummary?, data: Data?, problem: String?) {
        guard let binary else { return (nil, nil, nil) }
        let process = CompanionRuntime.current.childProcess()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["--json"]
        // A LaunchServices app gets a bare PATH; give the script the usual tool locations.
        var environment = CompanionRuntime.current.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        environment["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return (nil, nil, error.localizedDescription) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errors = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let line = errors.split(separator: "\n").last.map(String.init) ?? "exit \(process.terminationStatus)"
            return (nil, nil, line)
        }
        do { return (try JSONDecoder().decode(LemonSummary.self, from: data), data, nil) } catch {
            return (nil, nil, "unexpected output from lemon-money")
        }
    }
}
