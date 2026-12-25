import XCTest
@testable import OpenCAD

final class PolylineFitTests: XCTestCase {
    func testArcMeasurements() throws {
        var circle = try Polyline.parse("PLINE 100000000,0,1 100000010,0,1 C",layer:"A")
        for _ in 0..<2 {
            let values = try XCTUnwrap(PolylineMeasures(circle))
            XCTAssertEqual(values.length,10*Double.pi,accuracy:1e-9)
            XCTAssertEqual(try XCTUnwrap(values.area),25*Double.pi,accuracy:1e-9)
            circle.reverse()
        }
        circle.closed = false
        XCTAssertNil(PolylineMeasures(circle)?.area)
        XCTAssertEqual(try XCTUnwrap(PolylineMeasures(circle)).length,5*Double.pi,accuracy:1e-9)
    }

    func testCommandsWidthsAndRecovery() throws {
        var source = try Polyline.parse("PLINE 0,0 10,10 20,0 30,0 40,10",layer:"A")
        source.vertices[1].start = 2
        source.vertices[1].end = 5
        source.z = 8
        source.rgb = 0x123456
        let fit = try source.fitting(command:"pedit fit")
        XCTAssertEqual(fit.fitNodes,source.vertices)
        XCTAssertEqual(fit.id,source.id)
        XCTAssertEqual(fit.z,8)
        XCTAssertEqual(fit.rgb,source.rgb)
        XCTAssertGreaterThan(fit.vertices.count,source.vertices.count)
        XCTAssertEqual(fit.vertices[1].end,fit.vertices[2].start)
        XCTAssertEqual(fit.vertices[2].end,5)
        let spline = try fit.fitting(command:"SPLINE 0.05")
        XCTAssertEqual(spline,try source.fitting(command:"PEDIT SPLINE 0.05"))
        XCTAssertTrue(spline.vertices.allSatisfy { $0.bulge == 0 })
        XCTAssertEqual(try spline.fitting(command:"DECURVE"),source)
        var reversed = fit
        reversed.reverse()
        var original = source
        original.reverse()
        XCTAssertEqual(try reversed.fitting(command:"PEDIT DECURVE"),original)
        var modified = fit
        try modified.bisect(0)
        XCTAssertNil(modified.fitNodes)
        XCTAssertThrowsError(try modified.fitting(command:"DECURVE"))
        XCTAssertNil(try fit.broken(at:1).first?.fitNodes)
        let closed = try Polyline.parse("PLINE 0,0 180,0 180,100 0,100 C FIT",layer:"A")
        XCTAssertTrue(closed.closed)
        XCTAssertEqual(closed.vertices.count,4)
        XCTAssertTrue(closed.vertices.allSatisfy { abs($0.bulge-tan(Double.pi/8)) < 1e-10 })
        let arc = try Polyline.parse("PLINE 0,0 5,0,0.4142135623730951 10,5 13,12 FIT",layer:"A")
        XCTAssertEqual(arc.vertices[1].bulge,0.4142135623730951)
        for input in ["PEDIT","PEDIT FIT 2","SPLINE","SPLINE 0","SPLINE nan","SPLINE -1","DECURVE"] {
            XCTAssertThrowsError(try source.fitting(command:input))
        }
        XCTAssertThrowsError(try Polyline.parse("PLINE 0,0 1,0 0,0 FIT",layer:"A"))
        XCTAssertThrowsError(try Polyline.parse("PLINE 0,0 10,10 0,10 10,0 SPLINE 0.01",layer:"A"))
    }

    func testFitCopiesFollowTransforms() throws {
        let d = Drawing()
        let p = try Polyline.parse("PLINE 0,0 10,10 20,0 SPLINE 0.01",layer:"A")
        let first = Edit(poly:PolyChange(remove:[],add:[p]))
        let scene = try d.replay(History(done:[first]))
        let edge = try XCTUnwrap(scene.arrayObjects([p.id])[p.id])
        let move = try GroupTransform.edit("MOVE @20,5",group:[edge],drawing:scene)
        let moved = try d.replay(History(done:[first,move]))
        let root = try XCTUnwrap(moved.polylines[p.id])
        XCTAssertEqual(root.fitNodes?.first?.point,.init(20,5))
        var grid = LinePattern()
        grid.count = 2
        grid.rows = 1
        grid.dx = 50
        grid.linked = false
        let prepared = try grid.prepared(previous:nil)
        let copy = Edit(source:p.id,pattern:prepared)
        let array = try moved.replay(History(done:[first,move,copy]))
        let second = try XCTUnwrap(array.polylines[prepared.ids[0]])
        XCTAssertEqual(try second.fitting(command:"DECURVE").vertices.first?.point,.init(70,5))
    }

    func testFitExportAndReopen() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let p = try XCTUnwrap(d.polylines[0x3a])
            let arcs = try p.fitting(command:"FIT")
            let curve = try Polyline.parse("PLINE 200,0 210,10 220,0 SPLINE 0.05",layer:"Walls")
            let edit = Edit(poly:PolyChange(remove:[p.id],add:[arcs,curve]))
            let history = History(done:[edit])
            _ = try await Library.shared.save(history,item:item,source:d)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.polylines[p.id],arcs)
            XCTAssertEqual(scene.polylines[curve.id],curve)
            XCTAssertEqual(try scene.polylines[p.id]?.fitting(command:"DECURVE"),p)
            let undo = try scene.replay(History())
            XCTAssertEqual(undo.polylines,d.polylines)
            XCTAssertEqual(try undo.replay(history).polylines,scene.polylines)
            let copy = try await Library.shared.export(item,scene:scene,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            XCTAssertEqual(check.polylines[p.id],arcs.exportGeometry)
            XCTAssertTrue(check.polylines.values.contains { $0.vertices == curve.vertices && $0.fitNodes == nil })
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"fitted") }
        }
    }
}
