import XCTest
@testable import OpenCAD

final class BoundaryTraceTests: XCTestCase {
    private func edits(_ commands: [String],layer: String = "0") throws -> [Edit] {
        try commands.map { Edit(create:try Primitive($0,layer:layer)) }
    }

    func testCrossingsAdjacentRoomsAndDangles() throws {
        let source = try edits(["LINE -1,0 21,0","LINE 21,10 -1,10","LINE 0,-1 0,11",
                                "LINE 20,11 20,-1","LINE 8,-1 8,11","LINE 8,3 11,3"])
        let d = try Drawing().replay(History(done:source))
        XCTAssertThrowsError(try d.region(at:.init(1,1),elevation:nil,hidden:[]))
        let left = try d.region(at:.init(1,1),elevation:nil,hidden:[],trace:true)
        let right = try d.region(at:.init(15,1),elevation:0,hidden:[],trace:true)
        XCTAssertEqual(left.generated.count,1)
        XCTAssertEqual(right.generated.count,1)
        XCTAssertEqual(try XCTUnwrap(PolylineMeasures(left.path)?.area),80,accuracy:1e-8)
        XCTAssertEqual(try XCTUnwrap(PolylineMeasures(right.path)?.area),120,accuracy:1e-8)
        XCTAssertThrowsError(try d.region(at:.init(8,5),elevation:nil,hidden:[],trace:true))
        XCTAssertThrowsError(try d.region(at:.init(1,1),elevation:nil,hidden:["0"],trace:true))
        XCTAssertTrue(try d.traceBoundaries(elevation:1,hidden:[]).isEmpty)
    }

    func testReusesReversedBoundary() throws {
        let source = try edits(["LINE 0,0 10,0","LINE 10,0 10,10","LINE 10,10 0,10","LINE 0,10 0,0"])
        let path = try Polyline.parse("PLINE 10,10 10,0 0,0 0,10 C",layer:"0")
        let d = try Drawing().replay(History(done:source+[Edit(poly:.init(remove:[],add:[path]))]))
        let picked = try d.region(at:.init(5,5),elevation:nil,hidden:[],trace:true)
        XCTAssertEqual(picked.id,path.id)
        XCTAssertTrue(picked.generated.isEmpty)
    }

    func testOpenPathAndArcSplit() throws {
        let arc = try edits(["ARC 0,0 10 0 180","LINE -12,5 12,5"])
        let d = try Drawing().replay(History(done:arc))
        let region = try d.region(at:.init(0,8),elevation:0,hidden:[],trace:true)
        XCTAssertEqual(region.path.vertices.count,2)
        let peak = try XCTUnwrap(region.path.vertices.first { $0.bulge != 0 })
        XCTAssertEqual(peak.bulge,tan(Double.pi/6),accuracy:1e-9)
        let path = try Polyline.parse("PLINE 0,0 0,10 10,10 10,0",layer:"0")
        let add = Edit(poly:.init(remove:[],add:[path]))
        let gap = try Drawing().replay(History(done:[add]+edits(["LINE 0,0 9.999,0"])))
        XCTAssertTrue(try gap.traceBoundaries(elevation:nil,hidden:[]).isEmpty)
        let closed = try Drawing().replay(History(done:[add]+edits(["LINE 0,0 10,0"])))
        XCTAssertEqual(try closed.traceBoundaries(elevation:0,hidden:[]).count,1)
    }

    func testGeneratedHoleAndRoundTrip() async throws {
        for ext in ["dwg","dxf"] {
            let name = ext == "dwg" ? "Studio" : "Hatch"
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let layer = ext == "dwg" ? "Walls" : "Ring"
            let source = try edits(["LINE 2000,0 2020,0","LINE 2000,10 2000,0",
                                    "ARC 2010,10 10 0 180","LINE 2020,0 2020,10",
                                    "LINE 2005,2 2015,2","LINE 2015,2 2010,6","LINE 2005,2 2010,6"],layer:layer)
            let before = History(done:source)
            let staged = try d.replay(before)
            let region = try staged.region(at:.init(2010,15),elevation:0,hidden:["Grid","Symbols"],trace:true)
            XCTAssertEqual(region.generated.count,2)
            XCTAssertEqual(region.change(HatchSpec(style:.solid)).boundaries?.count,1)
            var spec = HatchSpec(style:.solid,holes:try XCTUnwrap(region.holes))
            spec.selectColor(30,layerRGB:0)
            let history = History(done:source+[Edit(hatch:region.change(spec))])
            _ = try await Library.shared.save(history,item:item,source:d)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.polylines.count,staged.polylines.count+2)
            XCTAssertEqual(scene.history.done.count,source.count+1)
            let repeated = try scene.region(at:.init(2010,15),elevation:0,hidden:["Grid","Symbols"],trace:true)
            XCTAssertEqual(repeated.id,region.id)
            XCTAssertTrue(repeated.generated.isEmpty)
            XCTAssertNil(repeated.holes)
            let undo = try scene.replay(before)
            XCTAssertEqual(undo.polylines,staged.polylines)
            XCTAssertEqual(undo.hatches.count,staged.hatches.count)
            XCTAssertEqual(try undo.replay(scene.history).polylines,scene.polylines)
            let copy = try await Library.shared.export(item,scene:scene,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let restored = try Drawing.load(temp)
            let fill = try XCTUnwrap(restored.hatches.last)
            XCTAssertEqual(fill.area,180+50*Double.pi,accuracy:0.1)
            XCTAssertEqual(fill.original?.links.count,2)
            XCTAssertEqual(fill.original?.verifiedReactors,true)
            XCTAssertEqual(restored.arcs.count,staged.arcs.count)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"trace") }
        }
    }
}
