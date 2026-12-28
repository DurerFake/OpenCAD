import XCTest
@testable import OpenCAD

final class HatchRegionTests: XCTestCase {
    func testNestedAndHidden() throws {
        let d = Drawing()
        let frame = try Polyline.parse("PLINE 0,0 100,0 100,100 0,100 C",layer:"A")
        let hole = CADCircle(center:.init(50,50,0),radius:20).boundary(id:3,layer:"B")
        let island = try Polyline.parse("PLINE 45,45 55,45 55,55 45,55 C",layer:"C")
        d.polylines = [frame.id:frame,hole.id:hole,island.id:island]
        func pick(_ x: Double,_ hidden: Set<String> = []) throws -> HatchRegion {
            try d.region(at:.init(x,50),elevation:nil,hidden:hidden)
        }
        XCTAssertEqual(try pick(10).holes,[hole.id,island.id].sorted())
        XCTAssertEqual(try pick(35).id,hole.id)
        XCTAssertEqual(try pick(35).holes,[island.id])
        XCTAssertEqual(try pick(50).id,island.id)
        XCTAssertEqual(try pick(50,["C"]).id,hole.id)
        XCTAssertEqual(try pick(10,["B","C"]).holes,[])
        XCTAssertThrowsError(try pick(30))
        XCTAssertThrowsError(try pick(-10))
        d.layerInfo["B"] = LayerInfo(rgb:0,off:false,frozen:false,locked:true)
        XCTAssertThrowsError(try pick(35))
        XCTAssertThrowsError(try pick(10))
        d.layerInfo = [:]
        d.hatchSpecs[frame.id] = HatchSpec(style:.solid,holes:[hole.id])
        XCTAssertNil(try pick(10).holes)
    }

    func testCommandElevationAndAmbiguity() throws {
        let d = Drawing()
        var top = try Polyline.parse("PLINE 0,0 20,0 20,20 0,20 C",layer:"A")
        top.z = 6
        let bottom = try Polyline.parse("PLINE 0,0 30,0 30,30 0,30 C",layer:"B")
        d.polylines = [top.id:top,bottom.id:bottom]
        let (p,z) = try HatchRegion.coordinates("hatch 1,2 6")
        XCTAssertThrowsError(try d.region(at:p,elevation:nil,hidden:[]))
        XCTAssertEqual(try d.region(at:p,elevation:z,hidden:[]).path,top)
        XCTAssertThrowsError(try d.region(at:p,elevation:2,hidden:[]))
        for bad in ["HATCH 1,2 Inf","HATCH @1,2","HATCH 1,2 3 4","HATCH 1,NaN","H 1,2"] {
            XCTAssertThrowsError(try HatchRegion.coordinates(bad))
        }
        let crossing = try Polyline.parse("PLINE 10,10 40,10 40,40 10,40 C",layer:"A")
        d.polylines[crossing.id] = crossing
        XCTAssertThrowsError(try d.region(at:p,elevation:0,hidden:[]))
    }

    func testRegionExport() async throws {
        for ext in ["dwg","dxf"] {
            let name = ext == "dwg" ? "Studio" : "Hatch"
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let layer = ext == "dwg" ? "Walls" : "Ring"
            let frame = Edit(create:try Primitive("RECTANG 2000,0 2020,20",layer:layer))
            let bore = Edit(create:try Primitive("CIRCLE 2010,10 4",layer:layer))
            var history = History(done:[frame,bore])
            let staged = try d.replay(history)
            let region = try staged.region(at:.init(2002,2),elevation:0,hidden:[])
            XCTAssertEqual(region.id,frame.id)
            XCTAssertEqual(region.holes,[bore.id])
            var spec = HatchSpec(style:.solid,holes:try XCTUnwrap(region.holes))
            spec.islandMode = .outer
            spec.selectColor(30,layerRGB:0)
            history.done.append(Edit(hatch:.init(boundary:region.id,spec:spec)))
            _ = try await Library.shared.save(history,item:item,source:d)
            let scene = try await Library.shared.open(item)
            let copy = try await Library.shared.export(item,scene:scene,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let restored = try Drawing.load(temp)
            let fill = try XCTUnwrap(restored.hatches.last)
            XCTAssertEqual(fill.roles,[1,16])
            XCTAssertEqual(fill.area,400-16*Double.pi,accuracy:0.1)
            let source = try XCTUnwrap(fill.original)
            XCTAssertTrue(source.verifiedReactors)
            XCTAssertEqual(source.links.count,2)
            XCTAssertNotNil(restored.polylines[source.links[0]])
            XCTAssertEqual(restored.circles[source.links[1]]?.radius,4)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"region") }
        }
    }
}
