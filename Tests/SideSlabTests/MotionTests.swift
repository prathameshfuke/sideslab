import SwiftUI
import XCTest
@testable import SideSlab

final class MotionTests: XCTestCase {
    func testSpringSettlesOnTarget() {
        var spring = Spring(0)
        spring.target = 1
        var frames = 0
        while !spring.step(1.0 / 120, tolerance: 0.001), frames < 600 { frames += 1 }
        XCTAssertEqual(spring.value, 1)
        XCTAssertLessThan(frames, 120, "should come to rest within a second")
    }

    func testEveryMotionStyleSettlesWithoutLeavingThePanel() {
        for style in MotionStyle.allCases {
            var spring = Spring(0), peak: CGFloat = 0, frames = 0
            spring.tune(stiffness: style.stiffness, ratio: style.dampingRatio)
            spring.target = 1
            while !spring.step(1.0 / 120, tolerance: 0.001), frames < 600 { peak = max(peak, spring.value); frames += 1 }
            XCTAssertLessThan(frames, 180, "\(style)")
            // The window leaves 70 points of room beyond the 320 point notch.
            XCTAssertLessThan((peak - 1) * NotchView.width, 70, "\(style)")
        }
    }

    func testClosingGathersFirstAndReachesTheEdgeWithSpeed() {
        for style in MotionStyle.allCases {
            var open = Spring(1), wide = Spring(1), frames = 0
            open.target = 0
            wide.target = 0
            style.tune(open: &open, wide: &wide, closing: true)
            while open.value > 0.002, frames < 600 {
                _ = open.step(1.0 / 120, tolerance: 0.001)
                _ = wide.step(1.0 / 120, tolerance: 0.001)
                frames += 1
                if (0.2...0.7).contains(open.value) { XCTAssertLessThan(wide.value, open.value, "\(style)") }
            }
            XCTAssertLessThan(frames, 50, "\(style) should close in about 0.4 seconds")
            XCTAssertLessThan(open.velocity, -1, "\(style) shouldn't creep in")
        }
    }

    func testSpringSurvivesAStalledFrame() {
        var spring = Spring(0)
        spring.target = 1
        _ = spring.step(5, tolerance: 0.001)
        XCTAssert((0...1.3).contains(spring.value))
    }

    func testSwipeInwardOpensFromEverySide() {
        XCTAssertGreaterThan(Swipe.opening(.left, dx: 10, dy: 0), 0)
        XCTAssertGreaterThan(Swipe.opening(.right, dx: -10, dy: 0), 0)
        XCTAssertGreaterThan(Swipe.opening(.top, dx: 0, dy: 10), 0)
        XCTAssertGreaterThan(Swipe.opening(.bottom, dx: 0, dy: -10), 0)
    }

    func testFlickBeatsPosition() {
        XCTAssertEqual(Swipe.target(progress: 0.2, velocity: 4), 1)
        XCTAssertEqual(Swipe.target(progress: 0.8, velocity: -4), 0)
        XCTAssertEqual(Swipe.target(progress: 0.6, velocity: 0), 1)
        XCTAssertEqual(Swipe.target(progress: 0.4, velocity: 0), 0)
    }

    func testDragStopsAtClosedAndResistsPastOpen() {
        XCTAssertEqual(Swipe.drag(0.1, by: -0.5), 0)
        XCTAssertEqual(Swipe.drag(0.2, by: 0.3), 0.5, accuracy: 0.0001)
        XCTAssertEqual(Swipe.drag(0.9, by: 0.6), 1.1, accuracy: 0.0001)
    }

    func testShapeTouchesItsOwnEdge() {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        for side in Side.allCases {
            let box = NotchShape(side: side, progress: 1, spread: 1, length: 200, depth: 150).path(in: rect).boundingRect
            switch side {
            case .left: XCTAssertEqual(box.minX, 0); XCTAssertEqual(box.maxX, 150, accuracy: 0.5)
            case .right: XCTAssertEqual(box.maxX, 400); XCTAssertEqual(box.minX, 250, accuracy: 0.5)
            case .top: XCTAssertEqual(box.minY, 0); XCTAssertEqual(box.maxY, 150, accuracy: 0.5)
            case .bottom: XCTAssertEqual(box.maxY, 400); XCTAssertEqual(box.minY, 250, accuracy: 0.5)
            }
        }
    }

    func testClosedShapeIsEmpty() {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        XCTAssert(NotchShape(side: .left, progress: 0, spread: 0, length: 200, depth: 150).path(in: rect).isEmpty)
    }
}
