import XCTest
@testable import OpenCAD

final class PolyCornerTests: XCTestCase {
    func testClosedAndSharedEdges() throws {
        var p = try Polyline.parse("PLINE 0,0 20,0 20,10 0,10 C",layer:"Walls")
        p.z = 7
        p.rgb = 0xF0A320
        let rounded = try PolyCorner("fillet 2 all").revised(p)
        XCTAssertEqual(rounded.id,p.id)
        XCTAssertEqual(rounded.z,p.z)
        XCTAssertEqual(rounded.rgb,p.rgb)
        XCTAssertTrue(rounded.closed)
        XCTAssertEqual(rounded.vertices.count,8)
        let measure = try XCTUnwrap(PolylineMeasures(rounded))
        XCTAssertEqual(measure.length,44+4*Double.pi,accuracy:1e-9)
        XCTAssertEqual(try XCTUnwrap(measure.area),184+4*Double.pi,accuracy:1e-9)
        p.reverse()
        let cw = try PolyCorner("FILLET 2 1").revised(p)
        XCTAssertEqual(cw.vertices[0].bulge,-tan(Double.pi/8),accuracy:1e-10)
        XCTAssertEqual(cw.vertices.count,5)
        for bad in ["FILLET 5 ALL","CHAMFER 2 8 ALL","FILLET NaN 1","FILLET 0 ALL",
                    "FILLET 1 0","FILLET 1 5","CHAMFER -1 2 ALL","CHAMFER 2 3 1 2"] {
            XCTAssertThrowsError(try PolyCorner(bad).revised(p))
        }
    }

    func testVariableWidthAndArcDistance() throws {
        var p = try Polyline.parse("PLINE 0,0 10,0,1 30,0",layer:"A")
        p.vertices[0].end = 10
        p.vertices[1].start = 10
        p.vertices[1].end = 30
        let chamfer = try PolyCorner("CHAMFER 3 \(5*Double.pi) 2").revised(p)
        let v = chamfer.vertices
        XCTAssertEqual(v.count,4)
        XCTAssertEqual(v[0].end,7,accuracy:1e-10)
        XCTAssertEqual(v[1].start,7,accuracy:1e-10)
        XCTAssertEqual(v[1].end,20,accuracy:1e-10)
        XCTAssertEqual(v[2].start,20,accuracy:1e-10)
        XCTAssertEqual(v[2].end,30)
        XCTAssertEqual(v[2].point.x,20,accuracy:1e-10)
        XCTAssertEqual(v[2].point.y,-10,accuracy:1e-10)
        XCTAssertEqual(v[2].bulge,tan(Double.pi/8),accuracy:1e-10)
        XCTAssertEqual(v.last,p.vertices.last)
        XCTAssertThrowsError(try PolyCorner("FILLET 1 1").revised(p))
        XCTAssertThrowsError(try PolyCorner("FILLET 1 3").revised(p))
    }

    func testAnalyticTangencies() throws {
        for start in ["-10,0","-10,-10,-0.4142135623730951"] {
            var p = try Polyline.parse("PLINE \(start) 0,0,-0.4142135623730951 10,10",layer:"A")
            for _ in 0..<2 {
                let path = try PolyCorner("FILLET 2 ALL").revised(p)
                let v = path.vertices
                XCTAssertEqual(v.count,4)
                let chord = v[2].point-v[1].point
                let radius = hypot(chord.x,chord.y)/(2*sin(2*atan(abs(v[1].bulge))))
                XCTAssertEqual(radius,2,accuracy:1e-9)
                for i in 1...2 {
                    let x = v[i].point-v[i-1].point, y = v[i+1].point-v[i].point
                    let a = atan2(x.y,x.x)+2*atan(v[i-1].bulge)
                    let b = atan2(y.y,y.x)-2*atan(v[i].bulge)
                    XCTAssertEqual(cos(a-b),1,accuracy:1e-12)
                }
                XCTAssertThrowsError(try PolyCorner("FILLET 2 ALL").revised(path))
                p.reverse()
            }
        }
        let flat = try Polyline.parse("PLINE 0,0 5,0 10,0 10,5",layer:"A")
        XCTAssertEqual(try PolyCorner("FILLET 1 ALL").revised(flat).vertices.count,5)
        XCTAssertThrowsError(try PolyCorner("FILLET 1 2").revised(flat))
    }

    func testRemoteEdgeInterference() throws {
        let p = try Polyline.parse("PLINE 0,0 10,0 10,10 8,10 8,0.2",layer:"Walls")
        XCTAssertEqual(PathAudit(p),.simple)
        for command in ["FILLET 4 2","CHAMFER 4 4 2"] {
            let tool = try PolyCorner(command)
            let preview = try tool.candidate(p)
            let audit = PathAudit(preview)
            XCTAssertEqual(audit,.conflict(1,4))
            XCTAssertGreaterThanOrEqual(audit.marks(in:preview).count,2)
            XCTAssertThrowsError(try tool.revised(p))
            XCTAssertEqual(PathAudit(p),.simple)
        }
        XCTAssertEqual(PathAudit(try PolyCorner("FILLET 1 2").revised(p)),.simple)
    }

    func testClosingSegmentAndArcAudit() throws {
        let p = try Polyline.parse("PLINE 0,0 0,10 10,0 10,10 C",layer:"A")
        XCTAssertEqual(PathAudit(p),.conflict(1,3))
        XCTAssertEqual(PathAudit(p).marks(in:p).count,2)
        var ring = try Polyline.parse("PLINE -5,0,1 5,0,1 C",layer:"A")
        XCTAssertEqual(PathAudit(ring),.simple)
        ring.vertices[1].bulge = -1
        XCTAssertEqual(PathAudit(ring),.conflict(0,1))
        ring.vertices[1].point = ring.vertices[0].point
        XCTAssertEqual(PathAudit(ring),.unresolved)
    }

    func testRoundTrip() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let outer = try XCTUnwrap(d.polylines[0x3a])
            let result = try PolyCorner("FILLET 10 ALL").revised(outer)
            let path = try Polyline.parse("PLINE 200,0 220,0 220,30",layer:"Walls")
            let bevel = try PolyCorner("CHAMFER 5 8 2").revised(path)
            let history = History(done:[Edit(poly:.init(remove:[outer.id],add:[result])),
                                        Edit(poly:.init(remove:[],add:[bevel]))])
            _ = try await Library.shared.save(history,item:item,source:d)
            let loaded = try await Library.shared.open(item)
            let undo = try loaded.replay(History())
            XCTAssertEqual(undo.polylines,d.polylines)
            XCTAssertEqual(try undo.replay(history).polylines,loaded.polylines)
            let copy = try await Library.shared.export(item,scene:loaded,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            XCTAssertEqual(check.polylines[outer.id]?.vertices,result.vertices)
            XCTAssertEqual(check.polylines.values.first(where:{ !$0.closed })?.vertices,bevel.vertices)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"poly-corner") }
        }
    }
}
