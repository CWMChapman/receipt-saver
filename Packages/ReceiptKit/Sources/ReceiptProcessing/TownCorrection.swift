import Foundation

/// Puts right a town misread by a letter or two ("4000 Roskikle"), using the map's address for
/// the same place. Only where the postcode comes right before the town and is the same in both.
enum TownCorrection {
    static func apply(to printed: String, found: String) -> String {
        let place = /\b(\d{4,5})[ \t]+([\p{L}\-]+)/
        for match in printed.matches(of: place) {
            guard let same = found.matches(of: place).first(where: { $0.output.1 == match.output.1 }) else { continue }
            let town = String(match.output.2)
            let correct = String(same.output.2)
            let distance = editDistance(Array(town.lowercased()), Array(correct.lowercased()))
            // Up to two letters, and never more than a quarter of the name.
            guard distance > 0, distance <= 2, distance * 4 <= correct.count else { continue }
            var result = printed
            result.replaceSubrange(
                match.output.2.startIndex..<match.output.2.endIndex,
                with: town == town.uppercased() ? correct.uppercased() : correct)
            return result
        }
        return printed
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                let next = min(row[j] + 1, row[j + 1] + 1, diagonal + (x == y ? 0 : 1))
                diagonal = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }
}
