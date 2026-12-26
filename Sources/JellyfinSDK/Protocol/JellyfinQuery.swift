import Foundation

/// Builds the query of the endpoints in this folder.
enum JellyfinQuery {
    /// Leaves out what has no value.
    static func items(_ values: [(name: String, value: String?)]) -> [URLQueryItem] {
        values.compactMap { name, value in
            value.nonEmpty.map { URLQueryItem(name: name, value: $0) }
        }
    }

    /// The server splits most lists at commas, but names (`genres`) at `|`, because a name can contain a comma.
    static func list(_ values: [String], separator: String = ",") -> String? {
        values.isEmpty ? nil : values.joined(separator: separator)
    }
}
