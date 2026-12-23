import AppKit
@testable import NudgeUI
import Testing

@Suite struct PopoverPlacementTests {
    private func side(anchorX: CGFloat, screenX: CGFloat = 0) -> NSRectEdge {
        PopoverPlacement.roomierSide(of: CGRect(x: anchorX, y: 500, width: 400, height: 56),
                                     in: CGRect(x: screenX, y: 0, width: 1512, height: 944))
    }

    @Test func opensAwayFromTheNearerScreenSide() {
        #expect(side(anchorX: 1100) == .minX)
        #expect(side(anchorX: 12) == .maxX)
    }

    @Test func centeredAnchorOpensRight() {
        #expect(side(anchorX: 556) == .maxX)
    }

    /// A display left of the primary one has negative coordinates; room is measured on that display.
    @Test func measuresRoomOnItsOwnDisplay() {
        #expect(side(anchorX: -412, screenX: -1512) == .minX)
        #expect(side(anchorX: -1500, screenX: -1512) == .maxX)
    }
}
