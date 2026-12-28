import XCTest
@testable import OpenCAD

final class LengthenTests: XCTestCase {
    func testLineAndInvalidCommands() throws {
        let source = Segment(id:7,layer:"A",kind:"LINE",a:.init(1,2,5),b:.init(4,6,5),rgb:0x012345)
        var lines = [source]
        try Edit(id:7,command:"lengthen start percent 200").apply(to:&lines)
        XCTAssertEqual(lines[0].a,.init(-2,-2,5))
        XCTAssertEqual(lines[0].b,source.b)
        XCTAssertEqual(lines[0].rgb,source.rgb)
        try Edit(id:7,command:"LENGTHEN END DELTA -5").apply(to:&lines)
        XCTAssertEqual(lines[0].b,.init(1,2,5))
        for args in ["END TOTAL NaN","START TOTAL 0","END DELTA -5","START PERCENT 100",
                     "END ANGLE 90","END TOTAL 3 x","TOTAL 8","BOTH TOTAL 10"] {
            XCTAssertThrowsError(try Edit(id:7,command:"LENGTHEN "+args).apply(to:&lines))
        }
        XCTAssertEqual(lines.count,1)
        XCTAssertEqual(lines[0].a,.init(-2,-2,5))
    }

    func testPolylineCutsAndExtensions() throws {
        var path = try Polyline.parse("PLINE 0,0 10,0,-1 20,0 20,5",layer:"Walls")
        path.vertices[1].start = 2
        path.vertices[1].end = 6
        let cut = try LengthChange("LENGTHEN END TOTAL \(10+Double.pi*2.5)").revised(path)
        XCTAssertEqual(cut.id,path.id)
        XCTAssertEqual(cut.vertices.count,3)
        XCTAssertEqual(cut.vertices[1].bulge,-tan(Double.pi/8),accuracy:1e-10)
        XCTAssertEqual(cut.vertices[1].end,4,accuracy:1e-10)
        XCTAssertEqual(cut.vertices[2].point.x,15,accuracy:1e-10)
        XCTAssertEqual(cut.vertices[2].point.y,5,accuracy:1e-10)
        let reverse = try LengthChange("LENGTHEN START TOTAL \(5+Double.pi*2.5)").revised(path)
        XCTAssertEqual(reverse.vertices[0].point.x,15,accuracy:1e-10)
        XCTAssertEqual(reverse.vertices[0].start,4,accuracy:1e-10)
        XCTAssertEqual(reverse.vertices.last,path.vertices.last)
        let whole = try LengthChange("LENGTHEN END TOTAL 10").revised(path)
        XCTAssertEqual(whole.vertices.count,2)
        XCTAssertEqual(whole.vertices.last?.point,.init(10,0))
        let extended = try LengthChange("LENGTHEN END DELTA \(Double.pi*2.5)").revised(cut)
        XCTAssertEqual(extended.vertices[1].bulge,-1,accuracy:1e-10)
        XCTAssertEqual(extended.vertices[1].end,cut.vertices[1].end)
        XCTAssertThrowsError(try LengthChange("LENGTHEN END TOTAL 50").revised(cut))
        path.closed = true
        XCTAssertThrowsError(try LengthChange("LENGTHEN END TOTAL 20").revised(path))
    }

    func testLengthHistoryAndNativeCopies() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let arc = try XCTUnwrap(CurveEdit(in:d,id:0x3f))
            let wrap = try LengthChange("LENGTHEN START DELTAANGLE 45").revised(arc)
            XCTAssertEqual(try XCTUnwrap(wrap.angles).x,7*Double.pi/4,accuracy:1e-10)
            XCTAssertEqual(wrap.angles?.y,arc.angles?.y)
            XCTAssertThrowsError(try LengthChange("LENGTHEN END ANGLE 360").revised(arc))
            XCTAssertThrowsError(try LengthChange("LENGTHEN START DELTAANGLE -91").revised(arc))
            let updated = try LengthChange("LENGTHEN END PERCENT 50").revised(arc)
            let line = try Edit(id:0x3b,command:"LENGTHEN START TOTAL 75")
            var path = try Polyline.parse("PLINE 200,0 210,0,-1 220,0 220,5",layer:"Walls")
            path.vertices[1].start = 2
            path.vertices[1].end = 6
            let shortened = try LengthChange("LENGTHEN END TOTAL \(10+Double.pi*2.5)").revised(path)
            let history = History(done:[line,Edit(curve:updated),Edit(poly:.init(remove:[],add:[path])),
                                        Edit(poly:.init(remove:[path.id],add:[shortened]))])
            _ = try await Library.shared.save(history,item:item,source:d)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.polylines[path.id],shortened)
            let undo = try scene.replay(History())
            XCTAssertEqual(undo.arcs,d.arcs)
            XCTAssertNil(undo.polylines[path.id])
            XCTAssertEqual(try undo.replay(history).polylines,scene.polylines)
            let copy = try await Library.shared.export(item,scene:scene,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            let edge = try XCTUnwrap(check.lines.first { $0.id == 0x3b })
            XCTAssertEqual(edge.a,.init(30,-15,0))
            XCTAssertEqual(edge.b,.init(30,60,0))
            XCTAssertEqual(try XCTUnwrap(check.arcs[0x3f]).sweep,Double.pi/4,accuracy:1e-10)
            let result = try XCTUnwrap(check.polylines.values.first { !$0.closed && $0.vertices.count == 3 })
            XCTAssertEqual(result.vertices[1].end,4,accuracy:1e-10)
            XCTAssertEqual(result.vertices[1].bulge,-tan(Double.pi/8),accuracy:1e-10)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"lengthen") }
        }
    }
}
