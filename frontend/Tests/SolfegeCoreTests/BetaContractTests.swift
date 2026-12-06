import XCTest
@testable import SolfegeCore

final class BetaContractTests: XCTestCase {
    func testOnlyCurrentDatedExplicitConsentIsAccepted() {
        XCTAssertFalse(AIConsentState(version:AIConsentState.currentVersion,accepted:false,acceptedAt:nil).isCurrent)
        XCTAssertFalse(AIConsentState(version:"previous-policy",accepted:true,acceptedAt:Date()).isCurrent)
        XCTAssertFalse(AIConsentState(version:AIConsentState.currentVersion,accepted:true,acceptedAt:nil).isCurrent)
        XCTAssertTrue(AIConsentState(version:AIConsentState.currentVersion,accepted:true,acceptedAt:Date()).isCurrent)
    }
    @MainActor func testSecurityFailuresNeverUseAutomaticNetworkRetries() {
        for code: URLError.Code in [.serverCertificateUntrusted,.serverCertificateHasBadDate,.serverCertificateHasUnknownRoot,.serverCertificateNotYetValid,.clientCertificateRejected,.clientCertificateRequired] {
            let error=URLError(code)
            XCTAssertNil(HTTPExamAPI.retryPolicy(error,trial:0))
            XCTAssertNotNil(NetworkDiagnostics.userMessage(error))
        }
        XCTAssertNil(NetworkDiagnostics.userMessage(URLError(.timedOut)))
        XCTAssertNotNil(HTTPExamAPI.retryPolicy(URLError(.networkConnectionLost),trial:0))
        XCTAssertNotNil(HTTPExamAPI.retryPolicy(URLError(.secureConnectionFailed),trial:0))
        XCTAssertNil(HTTPExamAPI.retryPolicy(URLError(.secureConnectionFailed),trial:1))
    }
    func testActivityCalendarUsesSeoulDatesAtMonthBoundary() {
        let value=ISO8601DateFormatter().date(from:"2026-11-30T15:00:00Z")!
        XCTAssertEqual(ActivityCalendar.monthKey(value),"2026-12")
        XCTAssertEqual(ActivityCalendar.seoul.component(.hour,from:value),0)
    }
}
