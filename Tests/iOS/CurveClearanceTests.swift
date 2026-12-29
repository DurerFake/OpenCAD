import XCTest
import simd
@testable import OpenCAD

final class CurveClearanceTests: XCTestCase {
    typealias P = SIMD3<Double>
    private func circle(_ center: P,_ r: Double,_ sweep: Double = 2 * .pi) -> CircularFeature {
        CircularFeature(id:1,layer:"0",range:0..<1,center:center,radius:r,start:0,
                        sweep:sweep,closed:abs(sweep) == 2 * .pi)
    }

    func testCrossingTangentNestedAndConcentric() throws {
        let c = circle(.zero,5)
        for (center,r,d) in [(P(6,0,3),5.0,3.0),(P(10,0,0),5,0),(P(1,0,0),2,2),(.zero,2,3)] {
            let result = try CurveClearance.measure(.curve(c),to:circle(center,r))
            XCTAssertEqual(result.pair.distance,d,accuracy:result.tolerance)
            XCTAssertEqual(simd_length(result.pair.a),5,accuracy:1e-12)
            XCTAssertEqual(simd_distance(result.pair.b,center),r,accuracy:1e-12)
        }
    }

    func testClockwiseArcAndFiniteEdge() throws {
        let arc = circle(.zero,5,-Double.pi/2)
        let p = try CurveClearance.measure(.point(P(-2,-5,3)),to:arc)
        XCTAssertEqual(p.pair.distance,sqrt(13),accuracy:p.tolerance)
        let edge = SurfaceSelection.Edge(P(3,-8,2),P(3,-6,2))
        let e = try CurveClearance.measure(.edge(edge),to:arc)
        XCTAssertEqual(e.pair.distance,hypot(sqrt(45)-5,2),accuracy:e.tolerance)
        XCTAssertEqual(e.pair.a,edge.b)
    }

    func testRotatedEllipseAgainstPointAndCircle() throws {
        let axis = P(0.6,0.8,0)
        let ellipse = try XCTUnwrap(Conic(center:.zero,u:axis*7,v:P(-1.6,1.2,0),
                                          start:0.37,sweep:2 * .pi,edges:4))
        var c = circle(.zero,7)
        c.ellipse = ellipse
        let point = try CurveClearance.measure(.point(.zero),to:c)
        XCTAssertEqual(point.pair.distance,2,accuracy:point.tolerance)
        let pair = try CurveClearance.measure(.curve(c),to:circle(axis*11,1))
        XCTAssertEqual(pair.pair.distance,3,accuracy:pair.tolerance)
    }

    func testTouchSelectionAndReset() throws {
        let edits = try ["CIRCLE 0,0 5","CIRCLE 15,0 3"].map { Edit(create:try Primitive($0,layer:"0")) }
        let d = try Drawing().replay(History(done:edits))
        d.fit()
        let size = CGSize(width:390,height:580)
        var m = Measurement(mode:.length,target:.curves)
        func tap(_ p: P,_ view: Camera,_ hidden: Set<String> = []) {
            m.tap(view.screen(p,in:d,size:size),camera:view,drawing:d,size:size,hidden:hidden)
        }
        tap(P(5,0,0),Camera())
        XCTAssertNotNil(m.curved.first)
        tap(P(5,0,0),Camera())
        XCTAssertNotNil(m.hint)
        let view = Camera(zoom:1.1,yaw:0.5,pitch:0.4)
        tap(P(12,0,0),view,["0"])
        XCTAssertNil(m.curved.reading)
        tap(P(12,0,0),view)
        XCTAssertEqual(try XCTUnwrap(m.curved.reading).pair.distance,7,accuracy:1e-8)
        tap(P(5,0,0),Camera())
        XCTAssertNil(m.curved.second)
        XCTAssertTrue(m.vertices.isEmpty)
        m.choose(.pointCurve)
        m.select(.zero)
        tap(P(5,0,0),Camera())
        XCTAssertEqual(try XCTUnwrap(m.curved.reading).pair.distance,5,accuracy:1e-8)
        m.select(P(1,1,1))
        XCTAssertNil(m.curved.reading)
    }
}
