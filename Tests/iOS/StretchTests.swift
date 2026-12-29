import XCTest
import simd
@testable import OpenCAD

final class StretchTests: XCTestCase {
    typealias XY = SIMD2<Double>
    typealias P = SIMD3<Double>

    func testPreviewSelectionAndReopen() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let preview = try await Library.shared.stretchPreview("stretch 31,1 -1,-1 @5,0",drawing:d,hidden:["Grid"])
            XCTAssertEqual(preview.count,2)
            XCTAssertEqual(preview.before.first { $0.id == 0x3b }?.a,P(30,0,0))
            XCTAssertEqual(preview.after.first { $0.id == 0x3b }?.a,P(35,0,0))
            let history = History(done:[preview.edit])
            _ = try await Library.shared.save(history,item:item,source:d)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.history.done.count,1)
            let undo = try scene.replay(History(redo:[preview.edit]))
            XCTAssertEqual(undo.polylines,d.polylines)
            XCTAssertEqual(undo.lines.first { $0.id == 0x3b }?.a,P(30,0,0))
            let copy = try await Library.shared.export(item,scene:scene,target:ext)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:file) }
            try copy.bytes.write(to:file)
            let result = try Drawing.load(file)
            XCTAssertEqual(result.lines.first { $0.id == 0x3b }?.a,P(35,0,0))
            XCTAssertEqual(result.lines.first { $0.id == 0x3b }?.b,P(30,60,0))
            let vertices = try XCTUnwrap(result.polylines[0x3a]?.vertices)
            XCTAssertEqual(vertices.map { $0.point },[XY(5,0),XY(180,0),XY(180,100),XY(0,100)])
            XCTAssertEqual(result.circles,d.circles)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"stretch") }
        }
    }

    func testArcEndpointsAndMajorSweep() throws {
        for sweep in [Double.pi/2,3*Double.pi/2] {
            let d = Drawing()
            let arc = try CADArc(center:P(3,4,5),radius:10,start:5,end:5+sweep)
            d.baseArcs[1] = arc
            d.base = arc.segments(id:1,layer:"0")
            let base = try d.replay(History())
            for i in [0.0,1.0] {
                let p = arc.point(i)
                let command = "STRETCH \(p.x-1),\(p.y-1) \(p.x+1),\(p.y+1) @3,2"
                let edit = try GroupTransform.edit(command,group:[base.lines[0]],drawing:base)
                let next = try base.replay(History(done:[edit]))
                let changed = try XCTUnwrap(next.arcs[1])
                XCTAssertEqual(changed.sweep,sweep,accuracy:1e-12)
                XCTAssertLessThan(simd_distance(changed.point(i),p+P(3,2,0)),1e-10)
                XCTAssertLessThan(simd_distance(changed.point(1-i),arc.point(1-i)),1e-10)
            }
        }
    }

    func testWidthsBulgesSplineSeamAndHiddenLayers() throws {
        let path = Polyline(id:Polyline.newID,layer:"0",vertices:[
            PolyVertex(point:.zero,bulge:0.5,start:1,end:3),PolyVertex(point:XY(8,0))])
        let spline = try CADSpline.parse("SPLINE CV 2 0,0 5,5,2 10,0 15,10 P",layer:"0")
        let start = [Edit(poly:.init(remove:[],add:[path])),Edit(spline:spline)]
        let d = try Drawing().replay(History(done:start))
        let command = "STRETCH 0,0 1,1 @-3,0"
        let (window,_) = try StretchWindow.parse(command)
        XCTAssertThrowsError(try window.selection(in:d,hidden:["0"]))
        let group = try window.selection(in:d,hidden:[])
        XCTAssertEqual(group.count,2)
        let edit = try GroupTransform.edit(command,group:group,drawing:d)
        let after = try d.replay(History(done:start+[edit]))
        let changed = try XCTUnwrap(after.splines[spline.id])
        XCTAssertEqual(changed.controls[0],P(-3,0,0))
        XCTAssertEqual(changed.controls[changed.uniqueCount],changed.controls[0])
        XCTAssertEqual(changed.weights,spline.weights)
        XCTAssertEqual(after.polylines[path.id]?.vertices.first,
                       PolyVertex(point:XY(-3,0),bulge:0.5,start:1,end:3))
        XCTAssertEqual(after.polylines[path.id]?.vertices.last,path.vertices.last)
    }

    func testNestedBlockMovesAsOneAndCircleKeepsRadius() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Bends",withExtension:"dxf"))
        let base = try Drawing.load(url)
        let circle = Edit(create:try Primitive("CIRCLE 0,0 7",layer:"0"))
        let d = try base.replay(History(done:[circle]))
        let command = "STRETCH -1,-1 1,1 @4,6"
        let (window,_) = try StretchWindow.parse(command)
        let group = try window.selection(in:d,hidden:[])
        XCTAssertEqual(group.count,2)
        let edit = try GroupTransform.edit(command,group:group,drawing:d)
        let moved = try d.replay(History(done:[circle,edit]))
        XCTAssertEqual(moved.circles[circle.id]?.center,P(4,6,0))
        XCTAssertEqual(moved.circles[circle.id]?.radius,7)
        XCTAssertEqual(moved.lines[0].a,d.lines[0].a+P(4,6,0))
        XCTAssertEqual(moved.lines[95].b,d.lines[95].b+P(4,6,0))
        XCTAssertEqual(moved.lines[96].a,d.lines[96].a)
    }

    func testUnsafeSelectionsAndCollapsedEdges() throws {
        let d = Drawing()
        d.base = [Segment(id:1,layer:"A",kind:"LINE",a:.zero,b:P(2,0,0)),
                  Segment(id:2,layer:"B",kind:"LINE",a:P(0,0,2),b:P(3,0,2))]
        let base = try d.replay(History())
        let (w,_) = try StretchWindow.parse("STRETCH -1,-1 1,1 @2,0")
        XCTAssertThrowsError(try w.selection(in:base,hidden:[]))
        let group = try w.selection(in:base,hidden:["B"])
        let change = try GroupTransform.edit("STRETCH -1,-1 1,1 @2,0",group:group,drawing:base)
        XCTAssertThrowsError(try base.replay(History(done:[change])))
        base.layerInfo["A"] = LayerInfo(rgb:0,off:false,frozen:false,locked:true)
        XCTAssertThrowsError(try w.selection(in:base,hidden:["B"]))
        for args in ["0,0 0,1 @1,2","0,0 1,1 @0,0","0,0 1,1 2,3","nan,0 1,1 @1,2"] {
            XCTAssertThrowsError(try StretchWindow.parse("STRETCH "+args))
        }
    }
}
