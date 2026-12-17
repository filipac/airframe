import Common
import Foundation

extension URL {
    var isJSONConfig: Bool { ["json", "json5"].contains(pathExtension.lowercased()) }
}

/// Foundation performs JSON5 parsing without evaluating JavaScript or shell expressions.
/// Decode into the same representation as TOML so both front ends share all validation.
func decodeJSON5Config(_ source: String) throws -> OrderedJson.JsonDict {
    let decoder = JSONDecoder()
    decoder.allowsJSON5 = true
    do {
        let root = try decoder.decode([String: OrderedJson].self, from: Data(source.utf8))
        try rejectDuplicateKeys(source, decoder: decoder)
        return OrderedJson.JsonDict(uniqueKeysWithValues: root.sortedEntries)
    } catch let error as DecodingError {
        switch error {
            case .dataCorrupted(let context), .typeMismatch(_, let context),
                 .valueNotFound(_, let context), .keyNotFound(_, let context):
                let location = context.codingPath.map(\.stringValue).joined(separator: ".")
                let reason = context.underlyingError.map { String(describing: $0) } ?? context.debugDescription
                throw JSON5ConfigError(message: "JSON5 \(location.isEmpty ? "config" : location) · \(reason)")
            @unknown default: throw error
        }
    }
}

private struct JSON5ConfigError: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

extension OrderedJson: Decodable {
    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let flag = try? value.decode(Bool.self) { self = .bool(flag) }
        else if let count = try? value.decode(Int64.self) { self = .int(count) }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if (try? decoder.unkeyedContainer()) != nil { self = try .array(value.decode([OrderedJson].self)) }
        else {
            guard (try? decoder.container(keyedBy: ConfigKey.self)) != nil else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "Expected an object, array, string, boolean or integer")
            }
            self = try .dict(.init(uniqueKeysWithValues: value.decode([String: OrderedJson].self).sortedEntries))
        }
    }
}

private struct ConfigKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(intValue: Int) { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
}

/// JSONDecoder silently chooses one value for repeated keys. On syntactically valid
/// input, scan only object key positions and let Foundation unescape each spelling.
private func rejectDuplicateKeys(_ source: String, decoder: JSONDecoder) throws {
    let bytes = Array(source.utf8)
    var objects: [[String: Int]] = []
    var containers: [UInt8] = []
    var i = 0, line = 1
    var expectingKey = false
    while i < bytes.count {
        let c = bytes[i]
        if c == 10 { line += 1 }
        if c == 47 && i + 1 < bytes.count {
            if bytes[i + 1] == 47 {
                while i < bytes.count && bytes[i] != 10 && bytes[i] != 13 { i += 1 }
                continue
            }
            if bytes[i + 1] == 42 {
                i += 2
                while i + 1 < bytes.count && !(bytes[i] == 42 && bytes[i + 1] == 47) {
                    if bytes[i] == 10 { line += 1 }
                    i += 1
                }
                i += 2
                continue
            }
        }
        let start = i
        let keyLine = line
        switch c {
            case 123: containers.append(c); objects.append([:]); expectingKey = true
            case 125: _ = containers.popLast(); _ = objects.popLast(); expectingKey = false
            case 91: containers.append(c); expectingKey = false
            case 93: _ = containers.popLast(); expectingKey = false
            case 44: expectingKey = containers.last == 123
            case 58: expectingKey = false
            case 34, 39:
                i += 1
                while i < bytes.count && bytes[i] != c {
                    if bytes[i] == 92 { i += 1 }
                    if i < bytes.count && bytes[i] == 10 { line += 1 }
                    i += 1
                }
            default:
                if expectingKey && c > 32 {
                    while i + 1 < bytes.count && bytes[i + 1] > 32 && ![47, 58, 44, 93, 125].contains(bytes[i + 1]) {
                        i += 1
                    }
                }
        }
        i += 1
        guard expectingKey, !objects.isEmpty, c > 32, ![123, 44].contains(c), i <= bytes.count else { continue }
        expectingKey = false
        let fragment = "{" + String(decoding: bytes[start..<i], as: UTF8.self) + ":0}"
        guard let key = try? decoder.decode([String: Int].self, from: Data(fragment.utf8)).keys.first else { continue }
        let index = objects.count - 1
        if let original = objects[index].updateValue(keyLine, forKey: key) {
            throw JSON5ConfigError(message: "JSON5 line \(keyLine) · duplicate key '\(key)' (first declared on line \(original))")
        }
    }
}
