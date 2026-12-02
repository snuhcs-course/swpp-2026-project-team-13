import XCTest
@testable import SolfegeCore

final class SupportMessageTests: XCTestCase {
    func testTitleAndBodyAreTrimmedAndLimitedLikeTheServer() throws {
        XCTAssertEqual(try SupportMessageDraft(title:"  제목 ",body:"\n본문\n").validated(),
                       SupportMessageDraft(title:"제목",body:"본문"))
        for draft in [SupportMessageDraft(title:" ",body:"x"),
                      SupportMessageDraft(title:"x\ny",body:"x"),
                      SupportMessageDraft(title:"x",body:"\0"),
                      SupportMessageDraft(title:String(repeating:"가",count:121),body:"x"),
                      SupportMessageDraft(title:"x",body:String(repeating:"가",count:4001))] {
            XCTAssertThrowsError(try draft.validated())
        }
    }
}
