import XCTest
@testable import SolfegeCore

final class DeploymentConfigurationTests: XCTestCase {
    func testDistributionMigratesAStoredDemoOrLocalServerWithoutReusingItsOrigin() {
        let actual = DeploymentConfiguration.initialConnection(savedServer:"http://192.168.0.2:8000/api/v1/",savedDemo:true,development:false)
        XCTAssertEqual(actual.server,DeploymentConfiguration.productionAPI)
        XCTAssertFalse(actual.demo)
    }
    func testDevelopmentModeRetainsItsServerButNeverRestoresTheLegacyDemo() {
        let actual = DeploymentConfiguration.initialConnection(savedServer:"http://localhost:8000/api/v1/",savedDemo:true,development:true)
        XCTAssertEqual(actual.server,"http://localhost:8000/api/v1/")
        XCTAssertFalse(actual.demo)
    }
}
