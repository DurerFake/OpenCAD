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
        var draft = TouchDraft(tool:.path,closed:true)
        try draft.add(a)
        try draft.add(b,ortho:true)
        XCTAssertEqual(draft.points.last,.init(1,6))
        XCTAssertThrowsError(try draft.result(layer:"A"))
        try draft.add(b)
        XCTAssertEqual(try draft.result(layer:"A").edges.count,3)
        _ = draft.points.popLast()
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

    func testDraftRoundTrip() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let draft = TouchDraft(tool:.polygon,mode:.edge,points:[.init(200,0),.init(210,0)])
            let result = try draft.result(layer:"Walls")
            let expected = try Polyline.parse("POLYGON 6 E 200,0 @10,0",layer:"Walls")
            let history = History(done:[result.edit])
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
