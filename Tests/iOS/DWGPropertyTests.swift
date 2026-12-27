import XCTest
@testable import OpenCAD

final class DWGPropertyTests: XCTestCase {
    func testPropertiesWithGeometryAndUndo() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        let original = try Data(contentsOf:item.url)
        let newLine = Edit(create:try Primitive("LINE 110,10 120,20",layer:"Grid"))
        let edits = [
            try Edit(id:0x33,command:"MOVE @10,0"),
            Edit(properties:PropertyChange(object:0x33,layer:"Walls",rgb:0x0000ff,aci:5)),
            Edit(properties:PropertyChange(object:0x3a,layer:"Grid",rgb:0xff0000,aci:1)),
            Edit(properties:PropertyChange(object:0x3f,layer:"Grid",rgb:0xff00ff)),
            Edit(properties:PropertyChange(object:0x40,layer:"Grid",rgb:0xffff00)),
            Edit(properties:PropertyChange(object:0x40,layer:"Grid")),
            newLine,
            Edit(properties:PropertyChange(object:newLine.id,layer:"Grid",rgb:0x00ffff)),
            Edit(properties:PropertyChange(layer:"Walls",rgb:0x00ff00,locked:true,aci:3))
        ]
        _ = try await Library.shared.save(History(done:edits),item:item,source:base)
        let scene = try await Library.shared.open(item)
        let copy = try await Library.shared.export(item,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try copy.bytes.write(to:temp)
        let (second,check) = try await Library.shared.importFile(temp)
        XCTAssertEqual(check.layerInfo,scene.layerInfo)
        XCTAssertFalse(check.editable("Walls"))
        XCTAssertEqual(check.layerInfo["Walls"]?.rgb,0x00ff00)
        let line = try XCTUnwrap(check.lines.first { $0.id == 0x33 })
        XCTAssertEqual(line.layer,"Walls")
        XCTAssertEqual(line.a.x,10)
        XCTAssertEqual(line.rgb,0x0000ff)
        XCTAssertEqual(check.polylines[0x3a]?.layer,"Grid")
        XCTAssertEqual(check.polylines[0x3a]?.rgb,0xff0000)
        XCTAssertEqual(check.lines.first { $0.id == 0x3f }?.rgb,0xff00ff)
        let circle = try XCTUnwrap(check.lines.first { $0.id == 0x40 })
        XCTAssertEqual(circle.layer,"Grid")
        XCTAssertNil(circle.rgb)
        XCTAssertEqual(check.lines.last?.rgb,0x00ffff)
        let unlock = Edit(properties:PropertyChange(layer:"Walls",rgb:0x00ff00,locked:false))
        let inherit = Edit(properties:PropertyChange(object:0x33,layer:"Grid"))
        let changed = try check.replay(History(done:[unlock,inherit]))
        let restored = try await Library.shared.export(second,scene:changed,target:"dwg")
        try restored.bytes.write(to:temp)
        let read = try Drawing.load(temp)
        XCTAssertTrue(read.editable("Walls"))
        XCTAssertEqual(read.layerInfo["Walls"]?.rgb,0x00ff00)
        let moved = try XCTUnwrap(read.lines.first { $0.id == 0x33 })
        XCTAssertEqual(moved.layer,"Grid")
        XCTAssertNil(moved.rgb)
        let undo = try scene.replay(History())
        let untouched = try await Library.shared.export(item,scene:undo,target:"dwg")
        XCTAssertEqual(untouched.bytes,original)
        XCTAssertEqual(try Data(contentsOf:item.url),original)
    }

    func testUnsafePropertyExportKeepsLocalState() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        for change in [PropertyChange(layer:"Walls",rgb:0x123456),
                       PropertyChange(object:0x33,layer:"Grid",rgb:0x123456),
                       PropertyChange(layer:"Local",rgb:0xff0000,create:true)] {
            _ = try await Library.shared.save(History(done:[Edit(properties:change)]),item:item,source:base)
            let scene = try await Library.shared.open(item)
            do {
                _ = try await Library.shared.export(item,scene:scene,target:"dwg")
                XCTFail("Unsafe style conversion")
            } catch is CADFailure {}
            let restored = try await Library.shared.open(item)
            if let id = change.object {
                XCTAssertEqual(restored.lines.first { $0.id == id }?.rgb,change.rgb)
            } else {
                XCTAssertEqual(restored.layerInfo[change.layer]?.rgb,change.rgb)
            }
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }
}
