import XCTest
@testable import Fanficly

/// A first page sorted by kudos that AO3 is too slow to answer loads again by
/// date updated (#247): the Popular tab's Harry Potter search got AO3's 503
/// "Page Responding Too Slowly" while Browse's date-sorted one loaded.
final class SlowSortFallbackTests: XCTestCase {
    private func kudosFandom() -> AO3SearchFilters {
        var f = AO3SearchFilters()
        f.fandomNames = ["Harry Potter - J. K. Rowling"]
        f.sortColumn = .kudosCount
        f.sortDirection = .desc
        return f
    }

    func test_slowKudosSearch_fallsBackToDateUpdated_keepingTheTag() throws {
        for error in [AO3Error.http(status: 503), .http(status: 525), .network(underlying: "The request timed out.")] {
            let fallback = try XCTUnwrap(SlowSortFallback.filters(for: kudosFandom(), after: error), "\(error)")
            XCTAssertEqual(fallback.sortColumn, .revisedAt)
            XCTAssertEqual(fallback.sortDirection, .desc)
            XCTAssertEqual(fallback.fandomNames, ["Harry Potter - J. K. Rowling"])
        }
    }

    func test_failuresAnotherRequestCantFix_keepTheError() {
        for error in [AO3Error.rateLimited, .unauthorized, .forbidden, .blockedByProtection,
                      .http(status: 404), .parseFailed(reason: "x")] {
            XCTAssertNil(SlowSortFallback.filters(for: kudosFandom(), after: error), "\(error)")
        }
    }

    func test_otherSorts_keepTheError() {
        var f = kudosFandom()
        f.sortColumn = .revisedAt
        XCTAssertNil(SlowSortFallback.filters(for: f, after: AO3Error.http(status: 503)))
        f.sortColumn = .bestMatch
        XCTAssertNil(SlowSortFallback.filters(for: f, after: AO3Error.http(status: 503)))
    }
}
