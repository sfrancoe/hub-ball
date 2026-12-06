import CoreGraphics
import Testing
import UIKit
@testable import Hub_Ball

struct HubBallAdaptiveLayoutTests {
    @Test func standardIPhonesAndFoldedDuoStayCompact() {
        // iPhone 18 Pro portrait
        #expect(!HubBallAdaptiveLayout.usesExpandedWorkspace(size: CGSize(width: 402, height: 874), idiom: .phone))
        // iPhone 18 Pro Max portrait
        #expect(!HubBallAdaptiveLayout.usesExpandedWorkspace(size: CGSize(width: 440, height: 956), idiom: .phone))
        // iPhone 18 Pro Max landscape (wide, but short height)
        #expect(!HubBallAdaptiveLayout.usesExpandedWorkspace(size: CGSize(width: 956, height: 440), idiom: .phone))
        // iPhone Duo folded (5.4" outer screen)
        #expect(!HubBallAdaptiveLayout.usesExpandedWorkspace(size: CGSize(width: 375, height: 812), idiom: .phone))
    }

    @Test func unfoldedIPhoneDuoAndIPadsUseExpandedWorkspace() {
        // iPhone Duo unfolded (7.6" inner canvas — portrait & landscape)
        #expect(HubBallAdaptiveLayout.usesExpandedWorkspace(size: CGSize(width: 712, height: 800), idiom: .phone))
        #expect(HubBallAdaptiveLayout.usesExpandedWorkspace(size: CGSize(width: 800, height: 712), idiom: .phone))
        // iPad mini & iPad Pro
        #expect(HubBallAdaptiveLayout.usesExpandedWorkspace(size: CGSize(width: 744, height: 1133), idiom: .pad))
        #expect(HubBallAdaptiveLayout.usesExpandedWorkspace(size: CGSize(width: 1032, height: 1376), idiom: .pad))
    }
}
