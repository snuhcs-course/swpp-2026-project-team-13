import XCTest
import SwiftUI
@testable import IPadApp

/// The top-left back control must never shorten its destination into "오늘의…".
@MainActor final class BackNavigationLayoutTests: XCTestCase {
    private static let titles = ["홈", "Practice", "클래식", "오늘의 트레이닝", "나가기", "돌아가기", "난이도 선택", "작곡가 선택", "연습 기록"]

    private func size<V: View>(_ view: V, width: CGFloat) -> CGSize {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 44))
    }

    func testBackLabelKeepsItsFullWidthWhenOfferedLess() {
        for title in Self.titles {
            let button = BackNavigationButton(title: title) {}
            let ideal = size(button, width: .greatestFiniteMagnitude)
            let text = size(Text(title).font(.system(size: 16)), width: .greatestFiniteMagnitude)
            XCTAssertGreaterThan(ideal.width, text.width, "\(title): chevron and the whole title")
            for offered in [12, 40, ideal.width - 1] as [CGFloat] {
                XCTAssertEqual(size(button, width: offered).width, ideal.width, accuracy: 0.5, "\(title) offered \(offered)pt")
            }
        }
    }
}
