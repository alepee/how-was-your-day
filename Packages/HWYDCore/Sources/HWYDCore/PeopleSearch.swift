import Foundation

/// Finds known people by name, as the user types it: case, accents and word order do not matter.
public enum PeopleSearch {
    /// People in the order a person reads a directory: by name, then by id so equal names stay put.
    public static func sorted(_ people: [VoicePerson]) -> [VoicePerson] {
        people.sorted {
            switch $0.name.localizedStandardCompare($1.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.id.uuidString < $1.id.uuidString
            }
        }
    }

    /// The people whose name holds every word of `query`, each as the start of one of its words.
    /// A name that starts with the query comes first, then the others, each group by name.
    /// An empty query returns everyone.
    public static func matches(_ query: String, in people: [VoicePerson]) -> [VoicePerson] {
        let terms = words(query)
        let sorted = sorted(people)
        guard !terms.isEmpty else { return sorted }
        let normalizedQuery = terms.joined(separator: " ")
        var leading: [VoicePerson] = [], others: [VoicePerson] = []
        for person in sorted {
            let name = words(person.name)
            guard terms.allSatisfy({ term in name.contains { $0.hasPrefix(term) } }) else { continue }
            if name.joined(separator: " ").hasPrefix(normalizedQuery) { leading.append(person) } else { others.append(person) }
        }
        return leading + others
    }

    /// Whether `name` holds every word of `query`, each as the start of one of its words. An empty
    /// query matches every name.
    public static func name(_ name: String, matches query: String) -> Bool {
        let terms = words(query), name = words(name)
        return terms.allSatisfy { term in name.contains { $0.hasPrefix(term) } }
    }

    /// The person named exactly `name`, ignoring case, accents and surrounding spaces.
    public static func exact(_ name: String, in people: [VoicePerson]) -> VoicePerson? {
        let target = words(name)
        guard !target.isEmpty else { return nil }
        return sorted(people).first { words($0.name) == target }
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
