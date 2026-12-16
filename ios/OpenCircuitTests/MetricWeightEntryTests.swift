import Foundation
import XCTest
@testable import OpenCircuit

final class MetricWeightEntryTests: XCTestCase {
    func testEnglishAndGermanDecimalInput() {
        let english = Locale(identifier: "en_SG")
        let german = Locale(identifier: "de_DE")

        XCTAssertEqual(MetricWeightEntry.parse("62", locale: english), 62)
        XCTAssertEqual(MetricWeightEntry.parse("62.5", locale: english), 62.5)
        XCTAssertEqual(MetricWeightEntry.parse("62,5", locale: german), 62.5)
        XCTAssertEqual(MetricWeightEntry.display(62.5, locale: english), "62.5")
        XCTAssertEqual(MetricWeightEntry.display(62.5, locale: german), "62,5")
    }

    func testPartialAndMalformedDraftsHaveNoStoredValue() {
        let german = Locale(identifier: "de_DE")
        for text in ["", "62,", "62.5", "62,5kg", "6,2,0", "-62", "NaN"] {
            XCTAssertNil(MetricWeightEntry.parse(text, locale: german), text)
        }
    }

    func testLocaleDigitsRoundTrip() {
        let arabic = Locale(identifier: "ar_EG")
        let text = MetricWeightEntry.display(62.5, locale: arabic)
        XCTAssertEqual(MetricWeightEntry.parse(text, locale: arabic), 62.5)
    }
}
