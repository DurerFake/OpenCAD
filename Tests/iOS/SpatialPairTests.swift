import XCTest
import simd
@testable import OpenCAD

final class SpatialPairTests: XCTestCase {
    typealias P = SIMD3<Double>
    typealias Feature = SpatialPair.Feature
    private func edge(_ a: P,_ b: P) -> Feature { .edge(.init(a,b)) }

    func testSkewParallelAndCrossing() throws {
        let d = Drawing()
        let baseline = edge(P(-4,0,0),P(5,0,0))
        let skew = edge(P(1,-3,4),P(1,7,4))
        let pair = try SpatialPair.measure(baseline,skew,in:d)
        XCTAssertEqual(pair.distance,4,accuracy:1e-10)
        XCTAssertEqual(try XCTUnwrap(pair.angle),90,accuracy:1e-10)
        XCTAssertLessThan(simd_distance(pair.a,P(1,0,0)),1e-10)
        XCTAssertLessThan(simd_distance(pair.b,P(1,0,4)),1e-10)
        let parallel = try SpatialPair.measure(baseline,edge(P(8,4,0),P(11,4,0)),in:d)
        XCTAssertEqual(parallel.distance,5,accuracy:1e-10)
        XCTAssertEqual(parallel.angle,0)
        let overlap = try SpatialPair.measure(baseline,edge(.zero,P(8,0,0)),in:d)
        XCTAssertEqual(overlap.distance,0,accuracy:1e-10)
        let crossing = try SpatialPair.measure(baseline,edge(P(-2,-2,0),P(2,2,0)),in:d)
        XCTAssertEqual(crossing.distance,0,accuracy:1e-10)
        XCTAssertEqual(try XCTUnwrap(crossing.angle),45,accuracy:1e-10)
        let shallow = try SpatialPair.measure(baseline,edge(P(-4,-1e-8,0),P(4,1e-8,0)),in:d)
        XCTAssertEqual(shallow.distance,0,accuracy:1e-12)
    }

    func testTrianglesAndPiercing() throws {
        let d = Drawing()
        d.faces = [
            Face(layer:"0",a:.zero,b:P(10,0,0),c:P(0,10,0)),
            Face(layer:"0",a:P(1,1,4),b:P(2,1,4),c:P(1,2,4)),
            Face(layer:"0",a:P(2,2,-1),b:P(2,2,1),c:P(2,6,1)),
            Face(layer:"0",a:P(13,4,0),b:P(16,4,0),c:P(13,7,0))
        ]
        d.fit()
        func face(_ i: Int) throws -> Feature {
            .face(try XCTUnwrap(SurfaceSelection.Polygon(i,in:d)))
        }
        let base = try face(0)
        let inside = try SpatialPair.measure(face(1),base,in:d)
        XCTAssertEqual(inside.distance,4,accuracy:1e-10)
        XCTAssertEqual(inside.a.z,4)
        XCTAssertEqual(inside.b.z,0)
        XCTAssertEqual(inside.angle,0)
        let through = try SpatialPair.measure(base,face(2),in:d)
        XCTAssertEqual(through.distance,0)
        XCTAssertEqual(try XCTUnwrap(through.angle),90,accuracy:1e-10)
        let coplanar = try SpatialPair.measure(face(3),base,in:d)
        XCTAssertEqual(coplanar.distance,7/sqrt(2.0),accuracy:1e-10)
        let piercing = try SpatialPair.measure(edge(P(2,1,-7),P(2,1,1)),base,in:d)
        XCTAssertEqual(piercing.distance,0)
        XCTAssertEqual(piercing.a,P(2,1,0))
        XCTAssertEqual(try XCTUnwrap(piercing.angle),90,accuracy:1e-10)
        let inclined = try SpatialPair.measure(edge(P(2,1,2),P(2,3,4)),base,in:d)
        XCTAssertEqual(inclined.distance,2,accuracy:1e-10)
        XCTAssertEqual(try XCTUnwrap(inclined.angle),45,accuracy:1e-10)
    }

    func testPickingAndRestart() throws {
        let d = Drawing()
        d.lines = [Segment(id:1,layer:"A",kind:"LINE",a:P(-4,0,0),b:P(5,0,0)),
                   Segment(id:2,layer:"B",kind:"LINE",a:P(1,-3,4),b:P(1,7,4))]
        d.fit()
        let size = CGSize(width:390,height:580)
        var m = Measurement(mode:.length,target:.edges)
        func tap(_ p: P,_ view: Camera,_ hidden: Set<String> = []) {
            m.tap(view.screen(p,in:d,size:size),camera:view,drawing:d,size:size,hidden:hidden)
        }
        tap(P(-2,0,0),Camera())
        XCTAssertNotNil(m.pair.first)
        tap(P(-1,0,0),Camera())
        XCTAssertNotNil(m.hint)
        XCTAssertNil(m.pair.result)
        let view = Camera(zoom:1.1,yaw:0.5,pitch:0.4)
        tap(P(1,5,4),view,["B"])
        XCTAssertNil(m.pair.result)
        tap(P(1,5,4),view)
        XCTAssertEqual(m.vertices.count,2)
        XCTAssertTrue(m.label.contains("最短距离 4"))
        XCTAssertTrue(m.label.contains("夹角 90"))
        tap(P(-2,0,0),Camera())
        XCTAssertNil(m.pair.second)
        XCTAssertTrue(m.vertices.isEmpty)
        m.choose(.point)
        XCTAssertNil(m.pair.first)
        XCTAssertTrue(m.vertices.isEmpty)
    }
}
