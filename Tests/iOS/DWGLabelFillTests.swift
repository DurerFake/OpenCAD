import XCTest
@testable import OpenCAD

final class DWGLabelFillTests: XCTestCase {
    func testNestedAttributesAndFillInOneExport() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"AttributeFill",withExtension:"dwg"))
        let (item,d) = try await Library.shared.importFile(url)
        let source = try XCTUnwrap(d.hatches.first?.original)
        let id = try XCTUnwrap(source.links.first)
        var circle = try XCTUnwrap(CurveEdit(in:d,id:id))
        circle.center.x = 232
        circle.radius = 8
        var spec = source.spec
        spec.selectColor(3,layerRGB:0)
        let a = AttributeChange(id:0x40,owner:0x3e,tag:"ID",value:"PUMP-A-1001")
        let b = AttributeChange(id:0x48,owner:0x46,tag:"ID",value:"B2")
        let history = History(done:[Edit(attribute:a),Edit(curve:circle),Edit(attribute:b),
                                    Edit(hatch:HatchChange(boundary:source.id,spec:spec))])
        _ = try await Library.shared.save(history,item:item,source:d)
        let scene = try await Library.shared.open(item)
        let output = try await Library.shared.export(item,scene:scene,target:"dwg")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:file) }
        try output.bytes.write(to:file)
        let read = try Drawing.load(file)
        XCTAssertEqual(read.labels,scene.labels)
        XCTAssertEqual(read.labels.filter { $0.attributeID != nil }.map { $0.text },["PUMP-A-1001","P-102","B2"])
        XCTAssertEqual(read.invisibleCount,3)
        XCTAssertEqual(read.circles[id]?.radius,8)
        XCTAssertEqual(read.circles[id]?.center.x,232)
        XCTAssertEqual(read.hatches.first?.original?.links,[id])
        XCTAssertEqual(read.hatches.first?.original?.verifiedReactors,true)
        XCTAssertEqual(read.hatches.first?.original?.spec.colorIndex,3)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testPlainAndMultilineTextWithExistingHatch() async throws {
        for name in ["Studio","Notes"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:"dwg"))
            let (original,base) = try await Library.shared.importFile(url)
            var spec = HatchSpec(style:.solid)
            spec.selectColor(5,layerRGB:0)
            let fill = Edit(hatch:HatchChange(boundary:0x40,spec:spec))
            let filled = try base.replay(History(done:[fill]))
            let first = try await Library.shared.export(original,scene:filled,target:"dwg")
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
            defer { try? FileManager.default.removeItem(at:file) }
            try first.bytes.write(to:file)
            let (item,d) = try await Library.shared.importFile(file)
            let label = try XCTUnwrap(d.labels.first { $0.textID == 0x45 })
            let text = name == "Notes" ? "一层平面\n"+String(repeating:"设备A",count:60) : "一层平面 A-02"
            let edit = Edit(textChanges:[TextChange(id:0x45,before:label.text,value:text)])
            var circle = try XCTUnwrap(CurveEdit(in:d,id:0x40))
            circle.radius = 7
            for actions in [[edit],[edit,Edit(curve:circle)]] {
                let scene = try d.replay(History(done:actions))
                let result = try await Library.shared.export(item,scene:scene,target:"dwg")
                try result.bytes.write(to:file)
                let read = try Drawing.load(file)
                XCTAssertEqual(read.labels,scene.labels)
                XCTAssertEqual(read.labels.first { $0.textID == 0x45 }?.text,text)
                XCTAssertEqual(read.circles,scene.circles)
                XCTAssertEqual(read.hatches.first?.original?.links,[0x40])
                XCTAssertEqual(read.hatches.first?.original?.verifiedReactors,true)
            }
            XCTAssertEqual(try Data(contentsOf:item.url),first.bytes)
        }
    }
}
