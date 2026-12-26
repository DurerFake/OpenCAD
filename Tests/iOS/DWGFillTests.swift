import XCTest
@testable import OpenCAD

final class DWGFillTests: XCTestCase {
    func testAddThenReviseMixedBoundaries() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        let path = try Polyline.parse("PLINE 200,0,0.25 260,0 260,50 200,50 C",layer:"Walls")
        let add = Edit(poly:PolyChange(remove:[],add:[path]))
        let hole = Edit(create:try Primitive("CIRCLE 230,25 6",layer:"Walls"))
        var pattern = HatchSpec(style:.pat,angle:0,pattern:"*DASH\n0,0,0,0,6,3,-2",holes:[hole.id])
        pattern.selectColor(30,layerRGB:0)
        var solid = HatchSpec(style:.solid)
        solid.selectColor(256,layerRGB:try XCTUnwrap(base.layerInfo["Symbols"]?.rgb))
        let history = History(done:[add,hole,Edit(hatch:HatchChange(boundary:path.id,spec:pattern)),
                                    Edit(hatch:HatchChange(boundary:0x40,spec:solid))])
        _ = try await Library.shared.save(history,item:item,source:base)
        let scene = try await Library.shared.open(item)
        let first = try await Library.shared.export(item,scene:scene,target:"dwg")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:file) }
        try first.bytes.write(to:file)
        let (second,read) = try await Library.shared.importFile(file)
        XCTAssertEqual(read.hatches.count,2)
        XCTAssertTrue(read.hatches.allSatisfy { $0.original?.verifiedReactors == true })
        let ring = try XCTUnwrap(read.hatches.first { $0.original?.links.count == 2 })
        let links = try XCTUnwrap(ring.original?.links)
        XCTAssertEqual(ring.rows.first?.dashes,[3,-2])
        XCTAssertEqual(ring.original?.spec.colorIndex,30)
        XCTAssertTrue(read.hatches.contains { $0.original?.links == [0x40] && $0.followsLayer })
        var outline = try XCTUnwrap(read.polylines[links[0]])
        outline.vertices[1].point.x = 265
        outline.vertices[0].bulge = -0.1
        var inner = try XCTUnwrap(CurveEdit(in:read,id:links[1]))
        inner.center.x = 231
        inner.radius = 7
        let reshape = Edit(poly:PolyChange(remove:[outline.id],add:[outline]))
        let revised = try read.replay(History(done:[reshape,Edit(curve:inner)]))
        let result = try await Library.shared.export(second,scene:revised,target:"dwg")
        try result.bytes.write(to:file)
        let (third,check) = try await Library.shared.importFile(file)
        let updated = try XCTUnwrap(check.hatches.first { $0.original?.links == links })
        XCTAssertEqual(updated.original?.id,ring.original?.id)
        XCTAssertTrue(updated.original?.verifiedReactors == true)
        XCTAssertEqual(updated.original?.outer.vertices,outline.vertices)
        XCTAssertEqual(check.circles[links[1]]?.radius,7)
        XCTAssertEqual(check.circles[links[1]]?.center.x,231)
        XCTAssertNotEqual(updated.area,ring.area)
        let circle = Edit(create:try Primitive("CIRCLE 310,25 5",layer:"Walls"))
        var nextSpec = HatchSpec(style:.solid)
        nextSpec.selectColor(5,layerRGB:0)
        let next = Edit(hatch:HatchChange(boundary:circle.id,spec:nextSpec))
        let expanded = try check.replay(History(done:[circle,next]))
        let more = try await Library.shared.export(third,scene:expanded,target:"dwg")
        try more.bytes.write(to:file)
        let finalScene = try Drawing.load(file)
        XCTAssertEqual(finalScene.hatches.count,3)
        XCTAssertTrue(finalScene.hatches.allSatisfy { $0.original?.verifiedReactors == true })
        XCTAssertEqual(finalScene.hatches.first { $0.original?.links == links }?.area,updated.area)
        XCTAssertEqual(finalScene.hatches.last?.original?.spec.colorIndex,5)
        XCTAssertEqual(try Data(contentsOf:second.url),first.bytes)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testRejectLossyColorGradientAndSharedReactor() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        let box = Edit(create:try Primitive("RECTANG 200,0 260,50",layer:"Walls"))
        let hole = Edit(create:try Primitive("CIRCLE 230,25 6",layer:"Walls"))
        var spec = HatchSpec(style:.grid,holes:[hole.id])
        spec.selectColor(5,layerRGB:0)
        var gradient = spec
        gradient.style = .gradient
        let custom = HatchSpec(style:.solid,firstRGB:0x123456)
        var other = HatchSpec(style:.solid)
        other.selectColor(1,layerRGB:0)
        let first = Edit(hatch:HatchChange(boundary:box.id,spec:spec))
        let second = Edit(hatch:HatchChange(boundary:hole.id,spec:other))
        for edits in [[first,second],[Edit(hatch:HatchChange(boundary:box.id,spec:gradient))],
                      [Edit(hatch:HatchChange(boundary:box.id,spec:custom))]] {
            let state = try base.replay(History(done:[box,hole]+edits))
            do {
                _ = try await Library.shared.export(item,scene:state,target:"dwg")
                XCTFail("Unsafe hatch export succeeded")
            } catch is CADFailure {}
        }
        let safe = try base.replay(History(done:[box,hole,first]))
        let output = try await Library.shared.export(item,scene:safe,target:"dwg")
        XCTAssertGreaterThan(output.bytes.count,try Data(contentsOf:url).count)
    }
}
