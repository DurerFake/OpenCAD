import XCTest
@testable import OpenCAD

final class PatternCatalogTests: XCTestCase {
    private let definitions = "\u{feff}; test\r\n*FIRST,示例\r\n0,0,0,0,1\r\n*BAD\r\n0,0,0,2,0\r\n*SECOND,砖缝,交错\r\n0,1,2,0,5,3,-2 ; dash\r\n90,0,0,0,6\r\n*SECOND,另一项\r\n45,0,0,0,4"

    func testFilesAndPreviews() throws {
        let file = PATCatalog.File(id:UUID(),name:"patterns.pat",bytes:Data(definitions.utf8),page:0)
        let result = try PATCatalog(file)
        XCTAssertEqual(result.entries.map(\.name),["FIRST","SECOND","SECOND"])
        XCTAssertEqual(result.entries.map(\.id),[2,6,9])
        XCTAssertEqual(result.rejected,[4])
        XCTAssertEqual(result.entries.filter { $0.matches("second") }.count,2)
        let entry = try XCTUnwrap(result.entries.first { $0.matches("砖缝") })
        XCTAssertEqual(entry.note,"砖缝,交错")
        XCTAssertEqual(entry.rows.count,2)
        XCTAssertEqual(entry.rows[0].dashes,[3,-2])
        XCTAssertFalse(entry.definition.contains("另一项"))
        let examples = try PATCatalog.examples()
        XCTAssertEqual(examples.entries.count,6)
        for pattern in examples.entries+result.entries {
            XCTAssertFalse(try pattern.sample().strokes.isEmpty)
        }
        for page in [39,41] {
            let data = try CADText.legacy("*GRID,工程\n90,0,0,0,2",page:page)
            let catalog = try PATCatalog(.init(id:UUID(),name:"test.pat",bytes:data,page:page))
            XCTAssertEqual(catalog.entries.first?.note,"工程")
        }
        for bad in ["","*EMPTY\n","*BAD\n0,0,0,0,2,0,0","0,0,0,0,2,-1","0,0,0,nan,1","0,0,0,0,1\u{0}"] {
            XCTAssertThrowsError(try PATCatalog(.init(id:UUID(),name:"test.pat",bytes:Data(bad.utf8),page:0)))
        }
        let huge = Data(repeating:65,count:PATCatalog.limit+1)
        XCTAssertThrowsError(try PATCatalog(.init(id:UUID(),name:"large.pat",bytes:huge,page:0)))
    }

    func testOriginAfterRotationAndScale() throws {
        let path = try Polyline.parse("PLINE 0,0 10,0 10,10 0,10 C",layer:"A")
        var spec = HatchSpec(style:.pat,angle:90,pattern:"0,1,2,0,3,1,-1",scale:2)
        spec.patternOrigin = .init(5,1)
        let h = try spec.build(path,in:[:])
        XCTAssertEqual(h.rows[0].origin.x,1,accuracy:1e-10)
        XCTAssertEqual(h.rows[0].origin.y,3,accuracy:1e-10)
        XCTAssertEqual(h.rows[0].offset.x,-6,accuracy:1e-10)
        XCTAssertEqual(h.area,100)
        XCTAssertFalse(h.strokes.isEmpty)
        XCTAssertTrue(h.strokes.allSatisfy { abs($0.x-1)<1e-9 || abs($0.x-7)<1e-9 })
        spec.patternOrigin = .init(.infinity,0)
        XCTAssertThrowsError(try spec.build(path,in:[:]))
    }

    func testProjectLibraryAndIndependentCopies() async throws {
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pat = local.appendingPathExtension("pat")
        defer { try? FileManager.default.removeItem(at:pat) }
        for ext in ["dwg","dxf"] {
            let dwg = ext == "dwg"
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:dwg ? "Studio" : "Hatch",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            try Data(definitions.utf8).write(to:pat)
            let catalog = try await Library.shared.addPatterns(item,url:pat,page:0)
            let duplicate = try await Library.shared.addPatterns(item,url:pat,page:0)
            XCTAssertEqual(catalog.id,duplicate.id)
            try Data("*BAD\n1".utf8).write(to:pat)
            do {
                _ = try await Library.shared.addPatterns(item,url:pat,page:0)
                XCTFail("Invalid catalog accepted")
            } catch is CADFailure {}
            let stored = try await Library.shared.catalogs(item)
            XCTAssertEqual(stored.count,1)
            let chosen = try XCTUnwrap(stored.first?.entries.first { $0.matches("砖缝") })
            let boundary = Edit(create:try Primitive("RECTANG 200,0 240,30",layer:dwg ? "Walls" : "Ring"))
            var spec = HatchSpec(style:.pat,angle:0,pattern:chosen.definition,scale:2)
            spec.patternOrigin = .init(201,3)
            spec.selectColor(30,layerRGB:0)
            let edit = Edit(hatch:.init(boundary:boundary.id,spec:spec))
            _ = try await Library.shared.save(History(done:[boundary,edit]),item:item,source:d)
            try await Library.shared.removePatterns(item,id:catalog.id)
            let missing = try await Library.shared.catalogs(item)
            XCTAssertTrue(missing.isEmpty)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.hatchSpecs[boundary.id],spec)
            let copy = try await Library.shared.export(item,scene:scene,target:ext)
            let temp = local.appendingPathExtension(ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            let hatch = try XCTUnwrap(check.hatches.last)
            XCTAssertEqual(hatch.rows.count,2)
            XCTAssertEqual(hatch.rows[0].origin,.init(203,7))
            XCTAssertEqual(hatch.rows[1].origin,.init(201,3))
            XCTAssertEqual(hatch.rows[0].dashes,[6,-4])
            XCTAssertTrue(hatch.original?.verifiedReactors == true)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if !dwg { try storeHatchProbe(copy.bytes,"pat-library") }
        }
    }
}
