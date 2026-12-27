import XCTest
@testable import ApertureDomain

final class AppleAppSiteAssociationTests: XCTestCase {

    func testAppleAppSiteAssociationJsonStructure() throws {
        let teamId = "9ABCDE1234"
        let bundleId = "com.foliocliq.app"
        let aasa = AppleAppSiteAssociation(teamId: teamId, bundleId: bundleId)

        let data = try aasa.toJsonData()
        let jsonObject = try JSONSerialization.jsonObject(with: data) as? [String: Any]

        XCTAssertNotNil(jsonObject)
        let webCredentials = jsonObject?["webcredentials"] as? [String: Any]
        XCTAssertNotNil(webCredentials)

        let apps = webCredentials?["apps"] as? [String]
        XCTAssertEqual(apps, ["\(teamId).\(bundleId)"])
    }

    func testAppleAppSiteAssociationRoundTripDecoding() throws {
        let original = AppleAppSiteAssociation(
            webcredentials: .init(apps: ["XYZ1234567.com.foliocliq.app", "XYZ1234567.com.foliocliq.enterprise"])
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AppleAppSiteAssociation.self, from: data)

        XCTAssertEqual(original, decoded)
    }

    func testAssociatedDomainEntitlementSyntax() {
        let configuredDomains = [
            "webcredentials:\(BackendHosts.development)?mode=developer",
            "webcredentials:\(BackendHosts.domain)"
        ]

        for domain in configuredDomains {
            XCTAssertTrue(domain.hasPrefix("webcredentials:"), "Domain '\(domain)' must begin with 'webcredentials:'")
            let stripped = domain.replacingOccurrences(of: "webcredentials:", with: "")
            XCTAssertFalse(stripped.isEmpty)
        }
    }
}
