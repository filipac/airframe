import Foundation
import SQLite3

struct MailItem: Identifiable, Equatable {
    let id: Int
    let sender: String
    let subject: String
    let date: Date
    let category: Int

    /// Compact age such as "5m", "3h", "2d".
    var age: String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 3600 { return "\(max(1, seconds / 60))m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }
}

struct MailSummary: Equatable {
    var total = 0
    var byCategory: [Int: Int] = [:]
    var items: [MailItem] = []
}

/// Unread mail from Spark Desktop, read straight from its local SQLite store (opened read-only).
/// Spark offers no scripting or API, so this depends on its private schema and may break with an update;
/// when anything is missing the widget simply does not appear.
enum SparkMail {
    static let bundlePrefix = "com.readdle.SparkDesktop"
    /// Spark's smart-inbox categories, as observed in its data.
    static let categories = [1: "people", 2: "notifications", 3: "newsletters"]

    static let database: String? = {
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return ["Spark Mail", "Spark Desktop", "Spark"]
            .map { support.appendingPathComponent("\($0)/core-data/messages.sqlite").path }
            .first { FileManager.default.fileExists(atPath: $0) }
    }()

    /// Primary keys of the accounts whose address (or title) is in `addresses`.
    private static func accountKeys(_ db: OpaquePointer?, matching addresses: [String]) -> [Int] {
        let wanted = Set(addresses.map { $0.lowercased().trimmingCharacters(in: .whitespaces) })
        guard !wanted.isEmpty else { return [] }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT pk, accountTitle, additionalInfo FROM accounts", -1, &statement, nil)
            == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var keys: [Int] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let title = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
            // The address lives in a JSON settings blob; its shape varies by account type.
            let info = sqlite3_column_text(statement, 2).map { String(cString: $0) } ?? ""
            let address = ((try? JSONSerialization.jsonObject(with: Data(info.utf8))) as? [String: Any])?["accountAddress"]
                as? String ?? ""
            if wanted.contains(title.lowercased()) || wanted.contains(address.lowercased()) {
                keys.append(Int(sqlite3_column_int64(statement, 0)))
            }
        }
        return keys
    }

    /// - Parameter ignoring: account addresses whose mail is left out of both the counts and the list.
    static func fetch(limit: Int = 8, ignoring: [String] = []) -> MailSummary? {
        guard let path = database else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 150)

        let ignored = accountKeys(db, matching: ignoring)
        let filter = ignored.isEmpty ? "" : " AND accountPk NOT IN (\(ignored.map(String.init).joined(separator: ",")))"

        var summary = MailSummary()
        var statement: OpaquePointer?
        let counts = "SELECT category, COUNT(*) FROM messages WHERE inInbox = 1 AND unseen = 1\(filter) GROUP BY category"
        guard sqlite3_prepare_v2(db, counts, -1, &statement, nil) == SQLITE_OK else { return nil }
        while sqlite3_step(statement) == SQLITE_ROW {
            let count = Int(sqlite3_column_int64(statement, 1))
            summary.byCategory[Int(sqlite3_column_int64(statement, 0))] = count
            summary.total += count
        }
        sqlite3_finalize(statement)

        // Recent mail from people (last 3 days) first, then everything newest first, so stale personal
        // mail does not bury what just arrived.
        let list = """
        SELECT pk, messageFrom, messageFromMailbox, subject, receivedDate, category FROM messages
        WHERE inInbox = 1 AND unseen = 1\(filter)
        ORDER BY (category = 1 AND receivedDate > ?) DESC, receivedDate DESC LIMIT ?
        """
        guard sqlite3_prepare_v2(db, list, -1, &statement, nil) == SQLITE_OK else { return summary }
        sqlite3_bind_int64(statement, 1, Int64(Date().timeIntervalSince1970) - 3 * 86400)
        sqlite3_bind_int(statement, 2, Int32(limit))
        func text(_ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }
        while sqlite3_step(statement) == SQLITE_ROW {
            summary.items.append(MailItem(
                id: Int(sqlite3_column_int64(statement, 0)),
                sender: displayName(from: text(1), mailbox: text(2)),
                subject: text(3),
                date: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 4))),
                category: Int(sqlite3_column_int64(statement, 5))
            ))
        }
        sqlite3_finalize(statement)
        return summary
    }

    /// `"Jane Doe" <jane@example.com>` → `Jane Doe`; falls back to the address.
    static func displayName(from header: String, mailbox: String) -> String {
        var name = header
        if let bracket = name.range(of: "<") { name = String(name[..<bracket.lowerBound]) }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ").union(.whitespaces))
        return name.isEmpty ? (mailbox.isEmpty ? header : mailbox) : name
    }
}
