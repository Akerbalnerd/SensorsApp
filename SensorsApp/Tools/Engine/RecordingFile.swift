import Foundation

/// A recording as a spreadsheet file (CSV): a line of column names, then a line for each moment.
struct RecordingFile: Sendable {
    struct Column: Sendable, Identifiable, Equatable {
        var id: Int
        var name: String
        /// One for each line. Nil where the sensor had no reading, or the reading is text.
        var values: [Double?]
        var hasNumbers: Bool { values.contains { $0 != nil } }
    }

    /// Seconds since the recording started.
    var times: [Double] = []
    var columns: [Column] = []

    static let leadingColumns = ["Time", "Seconds"]

    static func header(_ names: [String]) -> String {
        (leadingColumns + names).map(quoted).joined(separator: ",") + "\n"
    }

    static func line(date: String, seconds: Double, values: [String]) -> String {
        ([date, format(seconds, decimals: 2)] + values).map(quoted).joined(separator: ",") + "\n"
    }

    /// Reads a file written by `header` and `line`. A last line cut short by the app closing is left out.
    init(_ text: String) {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        if !text.hasSuffix("\n") { _ = lines.popLast() }
        guard let first = lines.first else { return }
        let names = Self.fields(first).dropFirst(Self.leadingColumns.count)
        columns = names.enumerated().map { Column(id: $0.offset, name: $0.element, values: []) }
        for line in lines.dropFirst() {
            let fields = Self.fields(line)
            guard fields.count == columns.count + Self.leadingColumns.count, let time = Double(fields[1]) else { continue }
            times.append(time)
            for index in columns.indices { columns[index].values.append(Double(fields[index + Self.leadingColumns.count])) }
        }
    }

    /// The points to draw, at most about `limit`. Keeps the highest and lowest value of each stretch, so spikes stay visible.
    func points(of column: Column, limit: Int = 600) -> [(time: Double, value: Double)] {
        let all = zip(times, column.values).compactMap { time, value in value.map { (time: time, value: $0) } }
        guard all.count > limit else { return all }
        let size = (all.count * 2 + limit - 1) / limit
        return stride(from: 0, to: all.count, by: size).flatMap { start -> [(time: Double, value: Double)] in
            let part = all[start..<min(all.count, start + size)]
            guard let low = part.min(by: { $0.value < $1.value }),
                  let high = part.max(by: { $0.value < $1.value }) else { return [] }
            if low.time == high.time { return [low] }
            return low.time < high.time ? [low, high] : [high, low]
        }
    }

    private static func quoted(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func fields(_ line: Substring) -> [String] {
        var fields = [""]
        var isQuoted = false
        var characters = line.makeIterator()
        var next = characters.next()
        while let character = next {
            next = characters.next()
            if character == "\"" {
                if isQuoted, next == "\"" {
                    fields[fields.count - 1].append("\"")
                    next = characters.next()
                } else {
                    isQuoted.toggle()
                }
            } else if character == ",", !isQuoted {
                fields.append("")
            } else {
                fields[fields.count - 1].append(character)
            }
        }
        return fields
    }
}
