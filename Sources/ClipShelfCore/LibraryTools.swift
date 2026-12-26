import Foundation

public enum LibraryError: Error { case name }

public struct SearchTerms {
    public var words: [String] = []
    var kind: ClipKind?
    var favorite = false
    var app: String?
    var folder: String?

    public init(_ query: String) {
        for part in query.split(whereSeparator: \.isWhitespace) {
            let token = String(part)
            let pair = token.split(separator: ":", maxSplits: 1)
            guard pair.count == 2 else {
                words.append(token)
                continue
            }
            let value = String(pair[1])
            switch pair[0].lowercased() {
            case "app": app = value
            case "in": folder = value
            case "is" where value == "favorite": favorite = true
            case "type" where ClipKind(rawValue: value) != nil: kind = ClipKind(rawValue: value)
            default: words.append(token)
            }
        }
    }
}

public enum Template {
    public static func fields(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.matches(of: /\{\{([\p{L}0-9_-]+)\}\}/).compactMap {
            let name = String($0.1)
            return seen.insert(name).inserted ? name : nil
        }
    }
    public static func fill(_ text: String, values: [String: String]) -> String {
        text.replacing(/\{\{([\p{L}0-9_-]+)\}\}/) { values[String($0.1)] ?? String($0.0) }
    }
}
