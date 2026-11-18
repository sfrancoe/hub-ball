import Foundation
import Testing
@testable import Hub_Ball

struct LabPhoneCanvasMetricsTests {
    @Test(arguments: [CGSize(width: 696, height: 980), CGSize(width: 976, height: 1200),
                      CGSize(width: 1328, height: 880), CGSize(width: 320, height: 500)])
    func everySizeFitsItsWindow(available: CGSize) {
        for size in LabPhoneSize.allCases {
            let value = LabPhoneCanvasMetrics(available: available, size: size)
            #expect(value.displayedSize.width <= available.width + 0.001)
            #expect(value.displayedSize.height <= available.height + 0.001)
            #expect(value.scale >= 1)
            #expect(value.logicalSize.width <= 402)
            #expect(value.logicalSize.height <= 778)
        }
    }
    @Test func allThreeSizesEnlargeTheSamePhoneLayout() {
        let values = LabPhoneSize.allCases.map { LabPhoneCanvasMetrics(available: CGSize(width: 1000, height: 1300), size: $0) }
        #expect(values.map(\.logicalSize) == Array(repeating: CGSize(width: 402, height: 778), count: 3))
        #expect(values.map(\.scale) == [1, 1.25, 1.5])
        #expect(values.map { $0.displayedSize.width } == [402, 502.5, 603])
    }
    @Test func narrowWindowsAdaptWithoutShrinkingPhoneText() {
        let value = LabPhoneCanvasMetrics(available: CGSize(width: 300, height: 600), size: .largest)
        #expect(value.scale == 1)
        #expect(value.logicalSize == CGSize(width: 300, height: 600))
    }
    @Test func shortWindowsKeepEnlargementAndAllowScrolling() {
        let value = LabPhoneCanvasMetrics(available: CGSize(width: 1000, height: 500), size: .largest)
        #expect(value.scale == 1.5)
        #expect(value.displayedSize.height == 500)
        #expect(value.logicalSize.height < 778)
    }
    @Test func invalidGeometryNeverProducesInvalidFrames() {
        for available in [CGSize.zero, CGSize(width: -1, height: 40), CGSize(width: 40, height: CGFloat.infinity)] {
            let value = LabPhoneCanvasMetrics(available: available, size: .largest)
            #expect(value.logicalSize == .zero)
            #expect(value.displayedSize == .zero)
        }
    }
}
