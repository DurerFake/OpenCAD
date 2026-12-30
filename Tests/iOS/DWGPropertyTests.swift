import XCTest
@testable import OpenCAD

final class DWGPropertyTests: XCTestCase {
    func testLayerChangesKeepHatchAndBoundarySeparate() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Gasket",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        var hole = try XCTUnwrap(CurveEdit(in:base,id:0x30))
        hole.radius = 7
        let history = History(done:[
            Edit(curve:hole),
            Edit(properties:PropertyChange(layer:"Outline",rgb:0x00ff00,create:true,aci:3)),
            Edit(properties:PropertyChange(object:0x30,layer:"Outline",rgb:0x0000ff,aci:5)),
            Edit(properties:PropertyChange(object:0x34,layer:"Outline",rgb:0xff0000,aci:1)),
            Edit(properties:PropertyChange(layer:"0",rgb:0xffff00,aci:2)),
            Edit(properties:PropertyChange(layer:"Outline",rgb:0x00ff00,locked:true,aci:3))
        ])
        _ = try await Library.shared.save(history,item:item,source:base)
        let scene = try await Library.shared.open(item)
        let copy = try await Library.shared.export(item,scene:scene,target:"dwg")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:file) }
        try copy.bytes.write(to:file)
        let (again,read) = try await Library.shared.importFile(file)
        XCTAssertEqual(read.layerInfo,scene.layerInfo)
        XCTAssertFalse(read.editable("Outline"))
        XCTAssertEqual(read.circles[0x30]?.radius,7)
        let moved = try XCTUnwrap(read.lines.first { $0.id == 0x30 })
        XCTAssertEqual(moved.layer,"Outline")
        XCTAssertEqual(moved.rgb,0x0000ff)
        XCTAssertEqual(read.polylines[0x34]?.rgb,0xff0000)
        XCTAssertEqual(read.hatches.first?.layer,"0")
        XCTAssertEqual(read.hatches.first?.original?.links,[0x2f,0x30])
        XCTAssertEqual(read.hatches.first?.original?.verifiedReactors,true)
        let unlock = Edit(properties:PropertyChange(layer:"Outline",rgb:0x00ff00))
        let inherit = Edit(properties:PropertyChange(object:0x30,layer:"0"))
        let restored = try read.replay(History(done:[unlock,inherit]))
        let output = try await Library.shared.export(again,scene:restored,target:"dwg")
        try output.bytes.write(to:file)
        let result = try Drawing.load(file)
        XCTAssertTrue(result.editable("Outline"))
        let originalLayer = try XCTUnwrap(result.lines.first { $0.id == 0x30 })
        XCTAssertEqual(originalLayer.layer,"0")
        XCTAssertNil(originalLayer.rgb)
        XCTAssertEqual(result.hatches.first?.original?.verifiedReactors,true)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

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

    func testCreateLayersThenMoveAddAndReopen() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        let original = try Data(contentsOf:item.url)
        let layer = "校核-01"
        let changes = [
            Edit(properties:PropertyChange(layer:layer,rgb:0xff0000,create:true)),
            Edit(properties:PropertyChange(layer:"Empty",rgb:0x00ffff,locked:true,create:true)),
            Edit(properties:PropertyChange(object:0x33,layer:layer)),
            Edit(create:try Primitive("LINE 110,10 120,20",layer:layer)),
            Edit(create:try Primitive("CIRCLE 135,10 4",layer:layer)),
            Edit(properties:PropertyChange(layer:layer,rgb:0x00ff00,locked:true,aci:3))
        ]
        _ = try await Library.shared.save(History(done:changes),item:item,source:base)
        let scene = try await Library.shared.open(item)
        let output = try await Library.shared.export(item,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let (copy,check) = try await Library.shared.importFile(temp)
        XCTAssertEqual(check.layerInfo,scene.layerInfo)
        XCTAssertEqual(check.layerInfo[layer]?.rgb,0x00ff00)
        XCTAssertFalse(check.editable(layer))
        XCTAssertFalse(check.editable("Empty"))
        XCTAssertFalse(check.lines.contains { $0.layer == "Empty" })
        XCTAssertEqual(Set(check.lines.filter { $0.layer == layer }.map { $0.id }).count,3)
        XCTAssertEqual(check.lines.first { $0.id == 0x33 }?.layer,layer)
        let more = [
            Edit(properties:PropertyChange(layer:layer,rgb:0x0000ff,locked:false)),
            Edit(properties:PropertyChange(layer:"阶段二",rgb:0xffff00,create:true)),
            Edit(properties:PropertyChange(object:0x33,layer:"阶段二",rgb:0xff0000))
        ]
        let revised = try check.replay(History(done:more))
        let second = try await Library.shared.export(copy,scene:revised,target:"dwg")
        try second.bytes.write(to:temp)
        let read = try Drawing.load(temp)
        XCTAssertEqual(read.layerInfo,revised.layerInfo)
        XCTAssertTrue(read.editable(layer))
        XCTAssertEqual(read.lines.first { $0.id == 0x33 }?.layer,"阶段二")
        XCTAssertEqual(try Data(contentsOf:item.url),original)
        XCTAssertEqual(try Data(contentsOf:copy.url),output.bytes)
        XCTAssertThrowsError(try read.replay(History(done:[Edit(properties:PropertyChange(layer:"empty",rgb:0xffffff,create:true))])))
    }

    func testEmptyLayerOnly() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        let change = Edit(properties:PropertyChange(layer:"Reserve",rgb:0xff0000,create:true))
        let scene = try base.replay(History(done:[change]))
        let output = try await Library.shared.export(item,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let read = try Drawing.load(temp)
        XCTAssertEqual(read.layerInfo["Reserve"]?.rgb,0xff0000)
        XCTAssertEqual(read.lines.map { $0.id },base.lines.map { $0.id })
        XCTAssertEqual(read.lines.map { $0.a },base.lines.map { $0.a })
        XCTAssertEqual(read.lines.map { $0.b },base.lines.map { $0.b })
        XCTAssertEqual(read.layers.count,base.layers.count+1)
    }

    func testUnsafePropertyExportKeepsLocalState() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        for change in [PropertyChange(layer:"Walls",rgb:0x123456),
                       PropertyChange(object:0x33,layer:"Grid",rgb:0x123456),
                       PropertyChange(layer:"Local",rgb:0x345678,create:true)] {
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
