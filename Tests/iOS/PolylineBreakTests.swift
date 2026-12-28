import XCTest
@testable import OpenCAD

final class PolylineBreakTests: XCTestCase {
    private func path() throws -> Polyline {
        var p = try Polyline.parse("PLINE 200,0 210,0,-1 230,0 240,0",layer:"Walls")
        p.vertices[1].start = 2
        p.vertices[1].end = 10
        return p
    }

    func testTouchProjectionAndWidth() throws {
        var p = try path()
        p.rgb = 0x993311
        p.z = 3
        let route = try PolylineBreak(p)
        let mid = 10+5*Double.pi
        XCTAssertEqual(try XCTUnwrap(route.nearest(.init(220,11),within:2)),mid,accuracy:1e-10)
        XCTAssertNil(route.nearest(.init(220,-10),within:2))
        XCTAssertEqual(route.nearest(.init(205,1),within:2),5)
        let parts = try route.cut(mid)
        XCTAssertEqual(parts.count,2)
        XCTAssertEqual(parts[0].id,p.id)
        XCTAssertNotEqual(parts[1].id,p.id)
        XCTAssertEqual(parts[1].z,3)
        XCTAssertEqual(parts[1].rgb,p.rgb)
        XCTAssertEqual(parts[0].vertices.last?.point,parts[1].vertices.first?.point)
        XCTAssertEqual(parts[0].vertices[1].end,6,accuracy:1e-10)
        XCTAssertEqual(parts[1].vertices[0].start,6,accuracy:1e-10)
        XCTAssertEqual(parts[0].vertices[1].bulge,-tan(Double.pi/8),accuracy:1e-10)
        let joined = try parts[0].joined(with:parts[1])
        XCTAssertEqual(try XCTUnwrap(PolylineMeasures(joined)).length,route.length,accuracy:1e-9)
        let atVertex = try route.cut(10)
        XCTAssertEqual(atVertex[0].vertices.count,2)
        XCTAssertEqual(atVertex[1].vertices[0],p.vertices[1])
        let trimmed = try route.cut(10,0)
        XCTAssertEqual(trimmed.count,1)
        XCTAssertEqual(trimmed[0].id,p.id)
        XCTAssertEqual(trimmed[0].vertices,Array(p.vertices.dropFirst()))
        XCTAssertThrowsError(try route.cut(0))
        XCTAssertThrowsError(try route.cut(0,route.length))
        XCTAssertThrowsError(try route.cut(8,8))
        XCTAssertThrowsError(try route.cut(.nan))
        XCTAssertThrowsError(try route.cut(-1))
        for invalid in ["BREAK","BREAK 1 2 3","BREAK NaN","BREAK 2 bad","TRIM 2"] {
            XCTAssertThrowsError(try route.parse(invalid))
        }
    }

    func testClosingArcAndMajorSweep() throws {
        let source = try Polyline.parse("PLINE 0,0 10,0 10,10,2 C",layer:"A")
        let path = try PolylineBreak(source)
        let v = source.vertices[2]
        let expected = v.position(to:source.vertices[0],fraction:0.8)
        let hit = try XCTUnwrap(path.nearest(expected,within:1e-6))
        XCTAssertEqual(hit,20+(path.length-20)*0.8,accuracy:1e-9)
        let single = try XCTUnwrap(path.cut(hit).first)
        XCTAssertFalse(single.closed)
        XCTAssertEqual(single.vertices.first?.point,single.vertices.last?.point)
        XCTAssertEqual(try XCTUnwrap(PolylineMeasures(single)).length,path.length,accuracy:1e-9)
        let wrap = try XCTUnwrap(path.cut(hit,4).first)
        XCTAssertEqual(wrap.vertices.first?.point,.init(4,0))
        XCTAssertEqual(try XCTUnwrap(PolylineMeasures(wrap)).length,hit-4,accuracy:1e-9)
        let reverse = try XCTUnwrap(path.cut(4,hit).first)
        XCTAssertEqual(try XCTUnwrap(PolylineMeasures(reverse)).length,path.length-hit+4,accuracy:1e-9)
        XCTAssertThrowsError(try path.cut(0,path.length))
    }

    func testCutAndReopen() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let outer = try XCTUnwrap(d.polylines[0x3a])
            let boundary = try PolylineBreak(outer)
            let (first,last) = try boundary.parse("break 540 30")
            let opened = try boundary.cut(first,last)
            XCTAssertEqual(opened[0].vertices.first?.point,.init(30,0))
            XCTAssertEqual(opened[0].vertices.last?.point,.init(0,20))
            let original = try path()
            let route = try PolylineBreak(original)
            let pieces = try route.cut(10+7.5*Double.pi,10+2.5*Double.pi)
            let history = History(done:[
                Edit(poly:.init(remove:[outer.id],add:opened)),
                Edit(poly:.init(remove:[],add:[original])),
                Edit(poly:.init(remove:[original.id],add:pieces))
            ])
            _ = try await Library.shared.save(history,item:item,source:d)
            let loaded = try await Library.shared.open(item)
            XCTAssertEqual(loaded.polylines.count,3)
            let undone = try loaded.replay(History(done:Array(history.done.dropLast())))
            XCTAssertEqual(undone.polylines[original.id],original)
            XCTAssertEqual(try undone.replay(history).polylines,loaded.polylines)
            let copy = try await Library.shared.export(item,scene:loaded,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            XCTAssertEqual(check.polylines.count,3)
            XCTAssertEqual(check.polylines[outer.id]?.vertices,opened[0].vertices)
            XCTAssertTrue(check.polylines.values.allSatisfy { !$0.closed })
            let lengths = check.polylines.values.compactMap { PolylineMeasures($0)?.length }.sorted()
            XCTAssertEqual(lengths.first ?? 0,10+2.5*Double.pi,accuracy:1e-9)
            XCTAssertEqual(lengths.last ?? 0,510,accuracy:1e-9)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"poly-break") }
        }
    }
}
