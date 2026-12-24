import Foundation
import Testing
@testable import ReceiptProcessing

@Suite struct TownCorrectionTests {
    private let roskilde = "Algade 10, 4000 Roskilde, Denmark"

    @Test(arguments: [
        ("Algade 10, 4000 Roskikle", "Algade 10, 4000 Roskilde"),
        ("ALGADE 10, 4000 ROSKIDLE", "ALGADE 10, 4000 ROSKILDE"),
        ("Algade 10\n4000 Roskildc", "Algade 10\n4000 Roskilde"),
    ])
    func takesTheMapsSpelling(printed: String, expected: String) {
        #expect(TownCorrection.apply(to: printed, found: roskilde) == expected)
    }

    @Test(arguments: [
        "Algade 10, 4000 Roskilde", // already right
        "ALGADE 10, 4000 ROSKILDE",
        "Algade 10, 4100 Roskikle", // another postcode
        "Algade 10, 4000 Ringsted", // another town
        "Algade 10, Roskikle", // no postcode to check against
        "",
    ])
    func leavesTheRest(printed: String) {
        #expect(TownCorrection.apply(to: printed, found: roskilde) == printed)
    }

    @Test func danishLettersCount() {
        #expect(TownCorrection.apply(to: "Torvet 1, 9670 Legstør", found: "Torvet 1, 9670 Løgstør, Denmark") == "Torvet 1, 9670 Løgstør")
    }

    /// Short names a letter apart are often two real places.
    @Test func shortTownsAreLeftAlone() {
        #expect(TownCorrection.apply(to: "Vej 1, 1234 Hov", found: "Vej 1, 1234 Tov, Denmark") == "Vej 1, 1234 Hov")
    }

    @Test func americanAddressesAreLeftAlone() {
        let printed = "1000 Lakeshore Drive, Seattle, WA 98101"
        #expect(TownCorrection.apply(to: printed, found: "1000 Queen Anne Ave N, Seattle, WA  98109, United States") == printed)
    }
}
