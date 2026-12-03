import XCTest
@testable import HWYDCore

final class PeopleSearchTests: XCTestCase {
    private let people = ["zoé Martin", "Émile Durand", "Léa Moreau", "Alice Bernard", "Marc Léandri", "élodie Roux"].map { VoicePerson(name: $0) }

    func testSortsByNameIgnoringCaseAndAccents() {
        XCTAssertEqual(PeopleSearch.sorted(people).map(\.name),
                       ["Alice Bernard", "élodie Roux", "Émile Durand", "Léa Moreau", "Marc Léandri", "zoé Martin"])
    }

    func testEmptyQueryReturnsEveryoneSorted() {
        XCTAssertEqual(PeopleSearch.matches("  ", in: people), PeopleSearch.sorted(people))
    }

    func testMatchesWordStartsIgnoringAccentsAndPutsLeadingMatchesFirst() {
        XCTAssertEqual(PeopleSearch.matches("lea", in: people).map(\.name), ["Léa Moreau", "Marc Léandri"])
        XCTAssertEqual(PeopleSearch.matches("EMI", in: people).map(\.name), ["Émile Durand"])
        XCTAssertEqual(PeopleSearch.matches("mar", in: people).map(\.name), ["Marc Léandri", "zoé Martin"])
    }

    func testEveryWordMustMatchInAnyOrder() {
        XCTAssertEqual(PeopleSearch.matches("martin zo", in: people).map(\.name), ["zoé Martin"])
        XCTAssertTrue(PeopleSearch.matches("lea roux", in: people).isEmpty)
    }

    func testMatchesAVoiceLabel() {
        XCTAssertTrue(PeopleSearch.name("Camille", matches: "cam"))
        XCTAssertTrue(PeopleSearch.name("Voix 3", matches: ""))
        XCTAssertFalse(PeopleSearch.name("Camille", matches: "mille"))
    }

    func testDoesNotMatchInsideAWord() {
        XCTAssertTrue(PeopleSearch.matches("rnard", in: people).isEmpty)
    }

    func testExactNameIgnoresCaseAccentsAndSpaces() {
        XCTAssertEqual(PeopleSearch.exact("  lea MOREAU ", in: people)?.name, "Léa Moreau")
        XCTAssertNil(PeopleSearch.exact("Léa", in: people))
        XCTAssertNil(PeopleSearch.exact("", in: people))
    }
}
