import XCTest
import simd
@testable import OpenCAD

final class SplineDistanceTests: XCTestCase {
    typealias P = SIMD3<Double>
    typealias Source = CurveClearance.Source

    func testSpanExtractionAgainstNativeDeBoor() throws {
        for command in ["FIT 0,0 1,8 3,4 7,2 12,6 C",
                        "CV 3 0,0 2,6,3 5,11 9,6,0.5 10,0 15,8",
                        "CV 3 0,0 2,6,3 5,11 9,6,0.5 10,0 P"] {
            let s = try CADSpline.parse("SPLINE "+command,layer:"0")
            let segments = try s.geometry()
            let spans = try SplineSpan.extract(s)
            XCTAssertEqual(segments.count,96*spans.count)
            for (i,span) in spans.enumerated() {
                let children = span.halves()
                for j in 0..<96 {
                    let p = segments[i*96+j].a
                    let t = Double(j)/96
                    XCTAssertLessThan(simd_distance(p,span.point(t)),1e-10)
                    XCTAssertLessThan(simd_distance(p,children[j/48].point(Double(j%48)/48)),1e-10)
                    XCTAssertLessThanOrEqual(simd_distance(p,span.a+(span.b-span.a)*t),span.deviation+1e-10)
                }
            }
        }
    }

    func testQuarterCircleRationalWeightsAndZ() throws {
        let curve = try CADSpline.parse("SPLINE CV 2 5,0 5,5,0.7071067811865476 0,5",layer:"0")
        let s = Source.spline(curve,0..<96)
        let p = try CurveClearance.measure(.point(P(6,8,12)),against:s)
        XCTAssertEqual(p.pair.distance,13,accuracy:p.tolerance)
        XCTAssertEqual(simd_length(p.pair.b),5,accuracy:1e-10)
        let circle = CircularFeature(id:2,layer:"0",range:96..<160,center:P(6,8,0),
                                     radius:1,start:0,sweep:2 * .pi,closed:true)
        let result = try CurveClearance.measure(s,to:circle)
        XCTAssertEqual(result.pair.distance,4,accuracy:result.tolerance)
        let reverse = try CurveClearance.measure(.curve(circle),against:s)
        XCTAssertEqual(reverse.pair.distance,4,accuracy:reverse.tolerance)
    }

    func testMultipleSpansAndEdge() throws {
        let s = try CADSpline.parse("SPLINE CV 2 -20,2 -15,0 -10,0 0,0 10,0",layer:"0")
        let q = try CADSpline.parse("SPLINE CV 2 3,4 5,0 7,4",layer:"0")
        let r = try CurveClearance.measure(.spline(s,0..<288),against:.spline(q,288..<384))
        XCTAssertEqual(r.pair.distance,2,accuracy:r.tolerance)
        let edge = Source.edge(.init(P(5,-1,0),P(5,1,0)))
        let gap = try CurveClearance.measure(edge,against:.spline(q,0..<96))
        XCTAssertEqual(gap.pair.distance,1,accuracy:gap.tolerance)
    }

    func testTouchSplineOnlyScene() throws {
        let a = try CADSpline.parse("SPLINE CV 2 0,0 5,10 10,0",layer:"0")
        let b = try CADSpline.parse("SPLINE CV 2 0,12 5,8 10,12",layer:"0")
        let d = try Drawing().replay(History(done:[Edit(spline:a),Edit(spline:b)]))
        d.fit()
        let camera = Camera(yaw:0.25,pitch:0.3)
        let size = CGSize(width:390,height:580)
        var m = Measurement(mode:.length,target:.curves)
        func tap(_ p: P,_ hidden: Set<String> = []) {
            m.tap(camera.screen(p,in:d,size:size),camera:camera,drawing:d,size:size,hidden:hidden)
        }
        tap(P(5,5,0),["0"])
        XCTAssertNil(m.curved.first)
        tap(P(5,5,0))
        XCTAssertEqual(m.curved.first?.outline(in:d).count,96)
        tap(P(0,0,0))
        XCTAssertNotNil(m.hint)
        XCTAssertNil(m.curved.reading)
        tap(P(5,10,0))
        XCTAssertEqual(try XCTUnwrap(m.curved.reading).pair.distance,5,accuracy:1e-7)
    }
}
