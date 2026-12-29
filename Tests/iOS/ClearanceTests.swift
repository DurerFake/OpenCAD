import XCTest
import simd
@testable import OpenCAD

final class ClearanceTests: XCTestCase {
    typealias P = SIMD3<Double>
    let size = CGSize(width:390,height:600)

    private func square() -> Drawing {
        let d = Drawing()
        let a = P(0,0,0), b = P(10,0,0), c = P(10,10,0), e = P(0,10,0)
        d.faces = [Face(layer:"plate",a:a,b:b,c:c,triangleIndex:0,triangleCount:2),
                   Face(layer:"plate",a:a,b:c,c:e,triangleIndex:1,triangleCount:2)]
        d.fit()
        return d
    }

    func testWholeFaceAndPlaneExtension() throws {
        let d = square()
        for view in [Camera(),Camera(zoom:0.9,offset:CGSize(width:11,height:-8),yaw:0.4,pitch:0.6)] {
            let tap = view.screen(P(8,2,0),in:d,size:size)
            var m = Measurement(mode:.length,target:.face)
            m.select(P(2,8,6))
            m.tap(tap,camera:view,drawing:d,size:size,hidden:["plate"])
            XCTAssertNotNil(m.hint)
            XCTAssertEqual(m.vertices.count,1)
            m.tap(tap,camera:view,drawing:d,size:size,hidden:[])
            XCTAssertEqual(m.vertices.last,P(2,8,0))
            XCTAssertEqual(m.clearance?.outline.count,4)
            XCTAssertEqual(m.clearance?.planeDistance,6)
            m.select(P(13,14,12))
            XCTAssertNil(m.clearance)
            m.tap(tap,camera:view,drawing:d,size:size,hidden:[])
            XCTAssertEqual(m.vertices.last,P(10,10,0))
            XCTAssertTrue(m.label.contains("最短距离 13"))
            XCTAssertTrue(m.label.contains("到平面 12"))
            m.choose(.edge)
            XCTAssertEqual(m.vertices,[P(13,14,12)])
            XCTAssertNil(m.clearance)
            m.tap(view.screen(P(5,0,0),in:d,size:size),camera:view,drawing:d,size:size,hidden:[])
            XCTAssertEqual(m.vertices.last,P(10,0,0))
            XCTAssertNil(m.clearance?.planeDistance)
        }
    }

    func testHiddenEdgeAndDiagonal() throws {
        let d = square()
        d.lines = [Segment(id:1,layer:"back",kind:"LINE",a:P(1,5,-2),b:P(9,5,-2))]
        d.fit()
        let view = Camera()
        let center = view.screen(P(5,5,0),in:d,size:size)
        XCTAssertNil(view.distanceEdge(center,in:d,size:size,hidden:[]))
        XCTAssertNil(view.distanceEdge(center,in:d,size:size,hidden:["back"]))
        let edge = try XCTUnwrap(view.distanceEdge(center,in:d,size:size,hidden:["plate"]))
        XCTAssertEqual(Clearance(from:P(3,7,2),edge:edge).end,P(3,5,-2))
        XCTAssertEqual(Camera(wireframe:true).distanceEdge(center,in:d,size:size,hidden:[]),edge)
        let sloped = SurfaceSelection.Edge(P(1,2,3),P(4,2,7))
        XCTAssertLessThan(simd_distance(Clearance.closest(P(2.5,5,5),to:sloped),P(2.5,2,5)),1e-10)
    }

    func testConcaveAndInclinedFaces() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Facets",withExtension:"dxf"))
        let d = try Drawing.load(url)
        let view = Camera()
        let tap = view.screen(P(2,3,1.5),in:d,size:size)
        let hit = try XCTUnwrap(view.surfaceHit(tap,in:d,size:size,hidden:[]))
        let notch = P(6,8,4.5)
        let outside = try XCTUnwrap(Clearance(from:notch,hit:hit,in:d))
        XCTAssertGreaterThan(simd_distance(notch,outside.end),0.1)
        XCTAssertEqual(try XCTUnwrap(outside.planeDistance),0,accuracy:1e-9)
        let normal = try XCTUnwrap(SurfaceSelection.Polygon(hit.index,in:d)?.plane?.normal)
        let inside = try XCTUnwrap(Clearance(from:hit.point+normal*7,hit:hit,in:d))
        XCTAssertEqual(try XCTUnwrap(inside.planeDistance),7,accuracy:1e-9)
        XCTAssertLessThan(simd_distance(hit.point,inside.end),1e-9)
    }

    func testZeroDistanceAndBentQuad() throws {
        let d = square()
        var m = Measurement(mode:.length,target:.face)
        let view = Camera()
        let p = P(3,2,0)
        m.select(p)
        m.tap(view.screen(p,in:d,size:size),camera:view,drawing:d,size:size,hidden:[])
        XCTAssertEqual(m.vertices,[p,p])
        d.faces[1] = Face(layer:"plate",a:.zero,b:P(10,10,0),c:P(0,10,3),triangleIndex:1,triangleCount:2)
        let hit = SurfaceHit(index:0,point:p,depth:0)
        let result = try XCTUnwrap(Clearance(from:P(0,10,3),hit:hit,in:d))
        XCTAssertNil(result.planeDistance)
        XCTAssertLessThan(simd_distance(result.end,P(0,10,3)),1e-10)
    }
}
