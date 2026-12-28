import XCTest
@testable import OpenCAD

final class TouchDraftTests: XCTestCase {
    func testCoordinateAndConstruction() throws {
        let a = try TouchDraft.coordinate("1,2")
        let b = try TouchDraft.coordinate("@3,4",from:a)
        XCTAssertEqual(b,.init(4,6))
        let p = try TouchDraft.coordinate("@10<-90",from:b)
        XCTAssertEqual(p.x,4,accuracy:1e-12)
        XCTAssertEqual(p.y,-4,accuracy:1e-12)
        for bad in ["@3,4","10<30","0,NaN","Inf,0","1,2,3"] {
            XCTAssertThrowsError(try TouchDraft.coordinate(bad))
        }
        var draft = TouchDraft(tool:.path)
        try draft.add(a)
        try draft.add(b,ortho:true)
        XCTAssertEqual(draft.points.last,.init(1,6))
        XCTAssertThrowsError(try draft.closePath())
        try draft.add(b)
        try draft.closePath()
        XCTAssertEqual(try draft.result(layer:"A").edges.count,3)
        draft.undoPoint()
        draft.undoPoint()
        XCTAssertThrowsError(try draft.add(.init(1,6)))
        draft.tool = .line
        XCTAssertThrowsError(try draft.add(b))
        XCTAssertEqual(try draft.result(layer:"A").edges.count,1)
        draft.tool = .rectangle
        XCTAssertThrowsError(try draft.result(layer:"A"))
        draft.points = [a,b]
        XCTAssertEqual(try draft.result(layer:"A").edges.count,4)
        draft.tool = .circle
        XCTAssertEqual(try draft.result(layer:"A").edges.first?.a,.init(6,2,0))
        draft.tool = .arc
        try draft.add(.init(7,10))
        XCTAssertThrowsError(try draft.result(layer:"A"))
        draft.points[2] = .init(7,2)
        XCTAssertFalse(try draft.result(layer:"A").edges.isEmpty)
    }

    func testCameraAndStrictSnap() throws {
        let d = Drawing()
        let size = CGSize(width:320,height:480)
        var view = Camera()
        view.zoom = 2
        view.offset = CGSize(width:20,height:-15)
        for z in [0.0,5.0] {
            d.lines = [Segment(id:1,layer:"A",kind:"LINE",a:.init(0,0,z),b:.init(10,0,z))]
            d.fit()
            let tap = view.screen(.init(5,0,z),in:d,size:size)
            func pick(_ hidden:Set<String>) throws -> SIMD2<Double> {
                try view.draftingPoint(tap,in:d,size:size,hidden:hidden,snap:.midpoint)
            }
            if z == 0 { XCTAssertEqual(try pick([]),.init(5,0)) }
            else { XCTAssertThrowsError(try pick([])) }
            XCTAssertThrowsError(try pick(["A"]))
            let q = view.screen(.init(4,1,0),in:d,size:size)
            let v = try view.draftingPoint(q,in:d,size:size,hidden:[],snap:nil)
            XCTAssertEqual(v.x,4,accuracy:1e-10)
            XCTAssertEqual(v.y,1,accuracy:1e-10)
        }
    }

    func testPolygons() throws {
        let square = try Polyline.parse("polygon 4 1,2 C 5",layer:"A")
        XCTAssertTrue(square.closed)
        XCTAssertEqual(square.vertices[0].point.y,-3,accuracy:1e-10)
        XCTAssertEqual(square.vertices[1].point.y,7,accuracy:1e-10)
        let tri = try Polyline.parse("POLYGON 3 1,2 I 5 90",layer:"A")
        XCTAssertEqual(tri.vertices[0].point.y,7,accuracy:1e-10)
        for bad in ["2 0,0 I 5","1025 0,0 I 5","4 1,1 C -1","4 E 0,0 0,0","4 0,0 I 5 NaN","4 E 0,0 1,1 2"] {
            XCTAssertThrowsError(try Polyline.parse("POLYGON "+bad,layer:"A"))
        }
    }

    func testArcInputAndUndo() throws {
        var d = TouchDraft(tool:.path,segment:.arc)
        try d.add(.zero)
        try d.add(.init(5,5),ortho:true)
        XCTAssertThrowsError(try d.result(layer:"A"))
        XCTAssertThrowsError(try d.add(.init(10,10)))
        XCTAssertEqual(d.through,.init(5,5))
        try d.add(.init(10,0))
        XCTAssertEqual(try XCTUnwrap(d.bends[0]).bulge,-1,accuracy:1e-12)
        d.segment = .tangent
        try d.add(.init(15,-5))
        XCTAssertEqual(try XCTUnwrap(d.bends[1]).bulge,tan(Double.pi/8),accuracy:1e-12)
        d.segment = .arc
        try d.add(.init(0,-5))
        try d.closePath()
        XCTAssertTrue(d.closed)
        XCTAssertEqual(try d.polyline(layer:"A").vertices.count,3)
        d.undoPoint()
        XCTAssertEqual(d.through,.init(0,-5))
        d.undoPoint()
        XCTAssertNil(d.through)
        d.undoPoint()
        XCTAssertEqual(d.segment,.tangent)
        d.undoPoint()
        XCTAssertEqual(d.through,.init(5,5))
        XCTAssertTrue(d.bends.isEmpty)
    }

    func testMixedPathCommands() throws {
        let path = try Polyline.parse("pline 1,0 a -1,0 @1,-1 0,-2 a 1,-2 c",layer:"A")
        XCTAssertTrue(path.closed)
        XCTAssertEqual(path.vertices.count,3)
        XCTAssertEqual(path.vertices[0].bulge,tan(3*Double.pi/8),accuracy:1e-12)
        XCTAssertEqual(path.vertices[1].bulge,0)
        XCTAssertGreaterThan(path.vertices[2].bulge,0)
        for args in ["A 0,0 1,1","0,0 T 1,1","0,0 1,0 T 2,0","0,0 A 1,1","0,0 A T 1,1",
                     "0,0 A 1,1 2,2","0,0 1,0 A C","0,0 1,0 1,1 C T 0,1"] {
            XCTAssertThrowsError(try Polyline.parse("PLINE "+args,layer:"A"))
        }
    }

    func testDraftRoundTrip() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let draft = TouchDraft(tool:.polygon,mode:.edge,points:[.init(200,0),.init(210,0)])
            let result = try draft.result(layer:"Walls")
            let expected = try Polyline.parse("POLYGON 6 E 200,0 @10,0",layer:"Walls")
            let mixed = try Polyline.parse("PLINE 240,0 250,0 T 260,10 A 265,15 270,10 270,20 C",layer:"Walls")
            let history = History(done:[result.edit,Edit(poly:.init(remove:[],add:[mixed]))])
            _ = try await Library.shared.save(history,item:item,source:d)
            let scene = try await Library.shared.open(item)
            let undo = try scene.replay(History())
            XCTAssertEqual(undo.polylines,d.polylines)
            XCTAssertEqual(try undo.replay(history).polylines,scene.polylines)
            let copy = try await Library.shared.export(item,scene:scene,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            let hex = try XCTUnwrap(check.polylines.values.first { $0.vertices.count == 6 })
            let saved = try XCTUnwrap(check.polylines.values.first { $0.vertices.count == 5 })
            XCTAssertTrue(saved.closed)
            for (v,w) in zip(saved.vertices,mixed.vertices) {
                XCTAssertEqual(v.point,w.point)
                XCTAssertEqual(v.bulge,w.bulge,accuracy:1e-12)
            }
            XCTAssertTrue(hex.closed)
            XCTAssertEqual(hex.layer,"Walls")
            for (v,w) in zip(hex.vertices,expected.vertices) {
                XCTAssertEqual(v.point.x,w.point.x,accuracy:1e-9)
                XCTAssertEqual(v.point.y,w.point.y,accuracy:1e-9)
            }
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"touch-draw") }
        }
    }
}
