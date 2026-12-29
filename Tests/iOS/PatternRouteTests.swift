import XCTest
import simd
@testable import OpenCAD

final class PatternRouteTests: XCTestCase {
    typealias P = SIMD3<Double>
    typealias XY = SIMD2<Double>
    private let source = Segment(id:1,layer:"0",kind:"LINE",a:P(0,0,0),b:P(2,0,0))

    func testBulgeAndTangentIncludingReverse() throws {
        let d = Drawing()
        let path = Polyline(id:2,layer:"Guide",vertices:[PolyVertex(point:.zero,bulge:1),
                                                       PolyVertex(point:XY(10,0)),PolyVertex(point:XY(10,10))])
        d.polylines[path.id] = path
        var spec = try LinePattern(mode:.path,count:3).prepared(previous:nil)
        spec.guideID = path.id
        let route = try PatternRoute(spec,drawing:d,source:source)
        XCTAssertEqual(route.length,5*Double.pi+10,accuracy:1e-10)
        spec.pitch = 2.5 * Double.pi
        let points = try spec.geometry(of:[source],in:d).lines
        XCTAssertLessThan(simd_distance(points[0].a,P(5,-5,0)),1e-10)
        XCTAssertLessThan(simd_distance(points[0].b,P(5,-3,0)),1e-10)
        XCTAssertLessThan(simd_distance(points[1].a,P(10,0,0)),1e-10)
        XCTAssertLessThan(simd_distance(points[1].b,P(8,0,0)),1e-10)
        spec.reversePath = true
        spec.pitch = 10
        let reverse = try spec.geometry(of:[source],in:d).lines
        XCTAssertLessThan(simd_distance(reverse[0].a,P(0,-10,0)),1e-10)
        XCTAssertLessThan(simd_distance(reverse[0].b,P(2,-10,0)),1e-10)
        spec.pitch = 20
        XCTAssertThrowsError(try spec.geometry(of:[source],in:d))
    }

    func testClosedGuidesAndNoDuplicateEnd() throws {
        let d = Drawing()
        d.circles[2] = CADCircle(center:P(0,0,0),radius:5)
        var spec = try LinePattern(mode:.path,count:4).prepared(previous:nil)
        spec.guideID = 2
        let circle = try spec.geometry(of:[source],in:d).lines
        XCTAssertLessThan(simd_distance(circle[2].a,P(-5,-5,0)),1e-10)
        XCTAssertLessThan(simd_distance(circle[2].b,P(-5,-7,0)),1e-10)
        spec.pitch = 10*Double.pi/3
        XCTAssertThrowsError(try spec.geometry(of:[source],in:d))
        spec.pitch = nil
        let path = try Polyline.parse("PLINE 1,2 11,2 11,12 1,12 C",layer:"0")
        d.polylines[path.id] = path
        spec.guideID = path.id
        spec.reversePath = true
        let route = try PatternRoute(spec,drawing:d,source:source)
        XCTAssertEqual(route.sample(0).point,XY(1,2))
        let reversed = try spec.geometry(of:[source],in:d).lines
        XCTAssertEqual(reversed.map { $0.a },[P(0,10,0),P(10,10,0),P(10,0,0)])
    }

    func testArcAndInvalidReferences() throws {
        let d = Drawing()
        d.arcs[2] = try CADArc(center:P(10,10,0),radius:5,start:0,end:Double.pi/2)
        var spec = try LinePattern(mode:.path,count:3,rotate:false).prepared(previous:nil)
        spec.guideID = 2
        let copies = try spec.geometry(of:[source],in:d).lines
        let u = 5/sqrt(2.0)
        XCTAssertLessThan(simd_distance(copies[0].a,P(u-5,u,0)),1e-10)
        XCTAssertLessThan(simd_distance(copies[1].b,P(-3,5,0)),1e-10)
        d.owners[2] = 5
        XCTAssertThrowsError(try spec.geometry(of:[source],in:d))
        spec.guideID = source.id
        XCTAssertThrowsError(try spec.geometry(of:[source],in:d))
        spec.guideID = 3
        d.lines = [Segment(id:3,layer:"0",kind:"LINE",a:P(0,0,1),b:P(10,0,1))]
        XCTAssertThrowsError(try spec.geometry(of:[source],in:d))
    }

    func testGuideEditAndOneStepPlacementRoundTrip() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let guide = try XCTUnwrap(d.lines.first { $0.id == 0x3b })
            let object = try XCTUnwrap(d.lines.first { $0.id == 0x40 })
            var spec = try LinePattern(mode:.path,count:4).prepared(previous:nil)
            spec.guideID = guide.id
            let route = try PatternRoute(spec,drawing:d,source:object)
            let edit = try route.placementEdit(spec,group:[object],drawing:d,moveSource:true)
            let first = try d.replay(History(done:[edit]))
            XCTAssertEqual(first.history.done.count,1)
            XCTAssertEqual(first.circles[object.id]?.center,P(30,0,0))
            XCTAssertEqual(first.circles[spec.ids[1]]?.center,P(30,40,0))
            XCTAssertEqual(try first.replay(History()).circles,d.circles)
            let stretch = try GroupTransform.edit("STRETCH 29,59 31,61 @0,30",group:[guide],drawing:first)
            let history = History(done:[edit,stretch])
            _ = try await Library.shared.save(history,item:item,source:d)
            let live = try await Library.shared.open(item)
            XCTAssertEqual(live.patterns[object.id]?.guideID,guide.id)
            XCTAssertEqual(live.circles[spec.ids[1]]?.center,P(30,60,0))
            XCTAssertThrowsError(try GroupTransform.edit("ERASE",group:[guide],drawing:live))
            let copy = try await Library.shared.export(item,scene:live,target:ext,snapshotArrays:true)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            XCTAssertEqual(check.circles.count,d.circles.count+3)
            for y in [0.0,30,60,90] {
                XCTAssertTrue(check.circles.values.contains(CADCircle(center:P(30,y,0),radius:6)))
            }
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"guidedPath") }
        }
    }

    func testGuidePickingAndOrdinaryFreeze() throws {
        let base = Drawing()
        base.base = [source,Segment(id:2,layer:"Guide",kind:"LINE",a:P(5,0,0),b:P(5,8,0))]
        let d = try base.replay(History())
        let size = CGSize(width:390,height:540)
        let view = Camera()
        let tap = view.screen(P(5,4,0),in:d,size:size)
        XCTAssertEqual(view.pickLine(tap,in:d,size:size,hidden:[],mode:.arrayGuide)?.id,2)
        XCTAssertNil(view.pickLine(tap,in:d,size:size,hidden:["Guide"],mode:.arrayGuide))
        var spec = try LinePattern(mode:.path,linked:false,count:3).prepared(previous:nil)
        spec.guideID = 2
        let edits = [Edit(source:source.id,pattern:spec),Edit(removing:[2])]
        let result = try d.replay(History(done:edits))
        XCTAssertEqual(result.lines.last?.a,P(0,8,0))
        spec.linked = true
        XCTAssertThrowsError(try d.replay(History(done:[Edit(source:source.id,pattern:spec),edits[1]])))
    }
}
