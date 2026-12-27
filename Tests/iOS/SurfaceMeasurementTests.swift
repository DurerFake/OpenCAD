import XCTest
import simd
@testable import OpenCAD

final class SurfaceMeasurementTests: XCTestCase {
    typealias Point = SIMD3<Double>
    private let size = CGSize(width:390,height:650)

    private func load(_ name: String,_ ext: String = "dxf") throws -> Drawing {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext))
        return try Drawing.load(url)
    }

    func testSlopedQuadAndInteriorSnap() throws {
        let d = try load("Mesh")
        XCTAssertEqual(d.faces.map { $0.triangleIndex },[0,1])
        XCTAssertEqual(d.faces.map { $0.triangleCount },[2,2])
        let a = Point(0.75,0.5,1), b = Point(2.25,1.5,3)
        for camera in [Camera(),Camera(zoom:1.25,offset:CGSize(width:23,height:-15),yaw:0.65,pitch:0.4,wireframe:true)] {
            var measure = Measurement(mode:.surface)
            let p = camera.screen(a,in:d,size:size), q = camera.screen(b,in:d,size:size)
            measure.tap(p,camera:camera,drawing:d,size:size,hidden:[])
            XCTAssertEqual(measure.surface.area,10,accuracy:1e-10)
            XCTAssertEqual(measure.surface.projected,6,accuracy:1e-10)
            XCTAssertEqual(try XCTUnwrap(measure.surface.perimeter),14,accuracy:1e-10)
            XCTAssertEqual(measure.surface.boundary.count,4)
            measure.tap(q,camera:camera,drawing:d,size:size,hidden:[])
            XCTAssertTrue(measure.surface.polygons.isEmpty)
            var length = Measurement(mode:.length,snap:.surface)
            length.tap(p,camera:camera,drawing:d,size:size,hidden:[])
            length.tap(q,camera:camera,drawing:d,size:size,hidden:[])
            XCTAssertLessThan(simd_distance(try XCTUnwrap(length.vertices.first),a),1e-9)
            XCTAssertLessThan(simd_distance(try XCTUnwrap(length.vertices.last),b),1e-9)
            XCTAssertTrue(length.label.contains("ΔZ 2"))
        }
    }

    func testConcavePolygonVoidAndPlaneAngle() throws {
        let d = try load("Facets")
        let camera = Camera()
        let notch = camera.screen(Point(6,8,4.5),in:d,size:size)
        XCTAssertNil(camera.surfaceHit(notch,in:d,size:size,hidden:[]))
        var m = Measurement(mode:.surface)
        let tap = camera.screen(Point(2,3,1.5),in:d,size:size)
        m.tap(tap,camera:camera,drawing:d,size:size,hidden:[])
        XCTAssertEqual(m.surface.area,120,accuracy:1e-10)
        XCTAssertEqual(m.surface.projected,96,accuracy:1e-10)
        XCTAssertEqual(m.surface.boundary.count,8)
        XCTAssertEqual(try XCTUnwrap(m.surface.perimeter),62,accuracy:1e-10)
        let front = StandardView.front.camera
        let wall = front.screen(Point(5,14,10),in:d,size:size)
        m.tap(wall,camera:front,drawing:d,size:size,hidden:[])
        XCTAssertEqual(m.surface.area,220,accuracy:1e-10)
        XCTAssertEqual(try XCTUnwrap(m.surface.angle),90,accuracy:1e-9)
        XCTAssertNil(m.surface.separation)
        XCTAssertNil(front.surfaceHit(wall,in:d,size:size,hidden:["Wall"]))
    }

    func testSharedEdgesAndParallelPlanes() throws {
        let d = Drawing()
        let a = Point(0,0,0), b = Point(3,0,0), c = Point(0,4,0), e = Point(3,4,0)
        let up = Point(0,0,7)
        d.faces = [Face(layer:"low",a:a,b:b,c:c),Face(layer:"low",a:b,b:e,c:c),
                   Face(layer:"high",a:a+up,b:c+up,c:b+up)]
        d.fit()
        let camera = Camera()
        let p = camera.screen(Point(1,1,0),in:d,size:size)
        let top = try XCTUnwrap(camera.surfaceHit(p,in:d,size:size,hidden:[]))
        let bottom = try XCTUnwrap(camera.surfaceHit(p,in:d,size:size,hidden:["high"]))
        XCTAssertEqual(top.index,2)
        XCTAssertEqual(bottom.index,0)
        var m = SurfaceSelection()
        XCTAssertNil(m.toggle(top,in:d))
        XCTAssertNil(m.toggle(bottom,in:d))
        XCTAssertEqual(try XCTUnwrap(m.separation),7,accuracy:1e-10)
        XCTAssertNil(m.toggle(top,in:d))
        let q = camera.screen(Point(2,3,0),in:d,size:size)
        let adjacent = try XCTUnwrap(camera.surfaceHit(q,in:d,size:size,hidden:[]))
        XCTAssertNil(m.toggle(adjacent,in:d))
        XCTAssertEqual(m.boundary.count,4)
        XCTAssertEqual(m.area,12,accuracy:1e-10)
        XCTAssertEqual(try XCTUnwrap(m.perimeter),14,accuracy:1e-10)
    }

    func testLegacyMeshAndIncompleteRuns() throws {
        for ext in ["dwg","dxf"] {
            let d = try load("Classic",ext)
            XCTAssertEqual(d.faces.filter { $0.triangleIndex == 0 }.count,8)
            for i in d.faces.indices {
                let polygon = try XCTUnwrap(SurfaceSelection.Polygon(i,in:d))
                XCTAssertTrue(polygon.range.contains(i))
                XCTAssertEqual(polygon.edges.count,polygon.range.count+2)
            }
        }
        let broken = Drawing()
        broken.faces = [Face(layer:"cut",a:.zero,b:.init(1,0,0),c:.init(0,1,0),triangleCount:2)]
        XCTAssertNil(SurfaceSelection.Polygon(0,in:broken))
    }

    func testConnectedShellAndHiddenCap() throws {
        for ext in ["dwg","dxf"] {
            let d = try load("Shell",ext)
            XCTAssertEqual(d.faces.count,22)
            let camera = Camera()
            let left = camera.screen(Point(1,2,5),in:d,size:size)
            let right = camera.screen(Point(11,2,0),in:d,size:size)
            var m = Measurement(mode:.component)
            m.tap(left,camera:camera,drawing:d,size:size,hidden:[])
            XCTAssertNil(m.hint)
            XCTAssertEqual(m.surface.polygons.count,6)
            XCTAssertEqual(m.surface.area,94,accuracy:1e-9)
            XCTAssertEqual(try XCTUnwrap(m.surface.volume),60,accuracy:1e-9)
            XCTAssertTrue(m.surface.boundary.isEmpty)
            XCTAssertTrue(m.label.contains("闭合体积"))
            m.tap(right,camera:camera,drawing:d,size:size,hidden:[])
            XCTAssertEqual(m.surface.polygons.count,5)
            XCTAssertNil(m.surface.volume)
            XCTAssertEqual(m.surface.area,82,accuracy:1e-9)
            XCTAssertEqual(try XCTUnwrap(m.surface.perimeter),14,accuracy:1e-9)
            m.tap(left,camera:camera,drawing:d,size:size,hidden:["Lid"])
            XCTAssertEqual(m.surface.polygons.count,5)
            XCTAssertNil(m.surface.volume)
            XCTAssertEqual(try XCTUnwrap(m.surface.perimeter),14,accuracy:1e-9)
            let front = StandardView.front.camera
            let side = front.screen(Point(1,0,3),in:d,size:size)
            m.tap(side,camera:front,drawing:d,size:size,hidden:["Lid"])
            XCTAssertTrue(m.surface.polygons.isEmpty)
            m.tap(side,camera:front,drawing:d,size:size,hidden:[])
            XCTAssertEqual(try XCTUnwrap(m.surface.volume),60,accuracy:1e-9)
        }
    }

    func testConnectedEdgesAndInstanceIsolation() throws {
        let d = Drawing()
        let a = Point.zero, b = Point(3,0,0), c = Point(0,4,0), e = Point(3,4,0)
        d.blocks = [BlockInstance(parent:nil,reference:1,definition:2,basis:matrix_identity_double3x3)]
        d.faces = [Face(layer:"a",a:a,b:b,c:c),Face(layer:"b",a:e,b:b,c:c),
                   Face(layer:"a",a:e,b:Point(5,4,0),c:Point(5,5,0)),
                   Face(layer:"a",a:a,b:b,c:Point(1,0,2),block:0)]
        var m = SurfaceSelection()
        let hit = SurfaceHit(index:0,point:a,depth:0)
        XCTAssertNil(m.connected(hit,in:d,hidden:[]))
        XCTAssertEqual(m.polygons.count,2)
        XCTAssertEqual(m.area,12)
        XCTAssertNil(m.volume)
        XCTAssertNil(m.connected(hit,in:d,hidden:[]))
        d.faces.append(Face(layer:"a",a:b,b:c,c:Point(0,0,5)))
        XCTAssertNil(m.connected(hit,in:d,hidden:[]))
        XCTAssertEqual(m.polygons.count,3)
        XCTAssertNil(m.perimeter)
        XCTAssertNil(m.volume)
        XCTAssertTrue(m.connectedLabel.contains("共边异常"))
        d.faces.append(Face(layer:"bad",a:a,b:b,c:c,triangleCount:2))
        XCTAssertNotNil(m.connected(SurfaceHit(index:2,point:e,depth:0),in:d,hidden:[]))
        XCTAssertEqual(m.polygons.count,3)
        XCTAssertNil(m.connected(SurfaceHit(index:2,point:e,depth:0),in:d,hidden:["bad"]))
        XCTAssertEqual(m.polygons.count,1)
    }

    func testIndexedDepthUsesLocalSurfaceHeight() throws {
        let d = Drawing()
        d.faces = [Face(layer:"slant",a:.init(0,0,9),b:.init(10,0,0),c:.init(0,10,0)),
                   Face(layer:"flat",a:.init(0,0,4),b:.init(10,0,4),c:.init(0,10,4))]
        for i in 0..<300 {
            let p = Point(Double(i+20),0,0)
            d.faces.append(Face(layer:"far",a:p,b:p+Point(1,0,0),c:p+Point(0,1,0)))
        }
        d.fit()
        XCTAssertNotNil(d.faceIndex)
        let camera = Camera()
        for (point,expected) in [(Point(1,1,7.2),0),(Point(6,2,4),1)] {
            let tap = camera.screen(point,in:d,size:size)
            let hit = try XCTUnwrap(camera.surfaceHit(tap,in:d,size:size,hidden:[]))
            XCTAssertEqual(hit.index,expected)
            XCTAssertLessThan(simd_distance(hit.point,point),1e-9)
        }
        let front = StandardView.front.camera
        let side = front.screen(.init(3,0,4),in:d,size:size)
        XCTAssertNil(front.surfaceHit(side,in:d,size:size,hidden:["slant"]))
    }
}
