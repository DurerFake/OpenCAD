import XCTest
@testable import OpenCAD

final class IslandTests: XCTestCase {
    private func file(_ name: String,_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext))
    }

    func testThreeIslandStyles() throws {
        for ext in ["dxf","dwg"] {
            let d = try Drawing.load(file("Islands",ext))
            XCTAssertTrue(d.omissions.isEmpty)
            XCTAssertEqual(d.hatches.map(\.islandMode),[.normal,.outer,.ignore])
            XCTAssertEqual(d.hatches.map(\.area),[272,256,400])
            for fill in d.hatches {
                let source = try XCTUnwrap(fill.original)
                XCTAssertEqual(source.loops.count,3)
                for style in [HatchStyle.solid,.gradient,.grid,.pat] {
                    var spec = source.spec
                    spec.style = style
                    spec.angle = 0
                    spec.spacing = 1
                    let preview = try spec.build(source.outer,in:source.loops)
                    XCTAssertEqual(preview.area,fill.area)
                    if style == .grid {
                        let center = source.outer.vertices[0].point.x+10
                        let crossing = stride(from:0,to:preview.strokes.count,by:2).contains { i in
                            let a = preview.strokes[i], b = preview.strokes[i+1]
                            return abs(a.y)<1e-9 && abs(b.y)<1e-9 && a.x<center && b.x>center
                        }
                        XCTAssertEqual(crossing,spec.mode != .outer)
                    }
                }
            }
        }
    }

    func testGrazingArcAndLargeRing() throws {
        let outer = try Polyline.parse("PLINE -20,-20 20,-20 20,20 -20,20 C",layer:"0")
        let cap = try Polyline.parse("PLINE -10,0,1 10,0 C",layer:"0")
        // Between display chords the true lower arc enters this narrow rectangle.
        var slot = try Polyline.parse("PLINE 0.19,-11 0.2,-11 0.2,-9.997 0.19,-9.997 C",layer:"0")
        let spec = HatchSpec(style:.solid,holes:[cap.id,slot.id])
        XCTAssertThrowsError(try spec.build(outer,in:[cap.id:cap,slot.id:slot])) { error in
            XCTAssertTrue(error.localizedDescription.contains("内环 1"))
        }
        slot.vertices[2].point.y = -10.01
        slot.vertices[3].point.y = -10.01
        XCTAssertNoThrow(try spec.build(outer,in:[cap.id:cap,slot.id:slot]))
        var large = Polyline(id:1,layer:"0",closed:true)
        var vertices = (0...4000).map { PolyVertex(point:.init(Double($0),0)) }
        vertices += [PolyVertex(point:.init(4000,10)),PolyVertex(point:.init(0,10))]
        large.vertices = vertices
        XCTAssertEqual(try HatchSpec(style:.solid).build(large,in:[:]).area,40000)
    }

    func testNewAndRevisedIslands() async throws {
        for ext in ["dwg","dxf"] {
            let dwg = ext == "dwg"
            let url = try file(dwg ? "Studio" : "Hatch",ext)
            let (item,d) = try await Library.shared.importFile(url)
            let layer = dwg ? "Walls" : "Ring"
            let outer = Edit(create:try Primitive("RECTANG 200,0 220,20",layer:layer))
            let hole = Edit(create:try Primitive("RECTANG 204,4 216,16",layer:layer))
            let island = Edit(create:try Primitive("RECTANG 208,8 212,12",layer:layer))
            var spec = HatchSpec(style:.solid,holes:[island.id,hole.id])
            spec.selectColor(30,layerRGB:0)
            spec.islandMode = .outer
            let history = History(done:[outer,hole,island,Edit(hatch:.init(boundary:outer.id,spec:spec))])
            _ = try await Library.shared.save(history,item:item,source:d)
            let scene = try await Library.shared.open(item)
            let fill = try XCTUnwrap(scene.hatches.last)
            XCTAssertEqual(fill.area,256)
            XCTAssertEqual(fill.roles,[1,0,16])
            let copy = try await Library.shared.export(item,scene:scene,target:ext)
            if !dwg { try storeHatchProbe(copy.bytes,"island-outer") }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let (second,opened) = try await Library.shared.importFile(temp)
            let source = try XCTUnwrap(opened.hatches.last?.original)
            XCTAssertEqual(source.spec.mode,.outer)
            XCTAssertEqual(source.links.count,3)
            XCTAssertTrue(source.verifiedReactors)
            var moved = try XCTUnwrap(opened.polylines[source.links[1]])
            for i in moved.vertices.indices {
                moved.vertices[i].point.x = moved.vertices[i].point.x == 208 ? 201 : 203
            }
            let relocation = Edit(poly:.init(remove:[moved.id],add:[moved]))
            let relocated = try opened.replay(History(done:[relocation]))
            XCTAssertEqual(relocated.hatches.last?.roles,[1,16,16])
            XCTAssertEqual(relocated.hatches.last?.area,248)
            XCTAssertEqual(try relocated.replay(History()).hatches.last?.area,256)
            let updatedCopy = try await Library.shared.export(second,scene:relocated,target:ext)
            if !dwg { try storeHatchProbe(updatedCopy.bytes,"island-relocated") }
            try updatedCopy.bytes.write(to:temp)
            let restored = try Drawing.load(temp)
            XCTAssertEqual(restored.hatches.last?.roles,[1,16,16])
            XCTAssertEqual(restored.hatches.last?.area,248)
            XCTAssertEqual(restored.hatches.last?.original?.links,source.links)
            XCTAssertEqual(restored.hatches.last?.original?.verifiedReactors,true)
            var revised = source.spec
            revised.islandMode = .ignore
            let change = Edit(hatch:.init(boundary:source.id,spec:revised))
            let updated = try opened.replay(History(done:[change]))
            XCTAssertEqual(updated.hatches.last?.area,400)
            let result = try await Library.shared.export(second,scene:updated,target:ext)
            if !dwg { try storeHatchProbe(result.bytes,"island-ignore") }
            try result.bytes.write(to:temp)
            let reread = try Drawing.load(temp)
            let last = try XCTUnwrap(reread.hatches.last)
            XCTAssertEqual(last.islandMode,.ignore)
            XCTAssertEqual(last.area,400)
            XCTAssertEqual(last.original?.links,source.links)
            XCTAssertEqual(last.original?.verifiedReactors,true)
            XCTAssertEqual(try updated.replay(History()).hatches.last?.area,256)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }
}
