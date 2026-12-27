import XCTest
@testable import OpenCAD

final class BlockColorTests: XCTestCase {
    private let original: [UInt32] = [0xff0000,0xff00ff,0x00ff00,0xff00ff,0x00ffff,0xff00ff]
    private let revised: [UInt32] = [0x0000ff,0xff0000,0x00ff00,0xff0000,0x00ffff,0xff0000]
    private var colors: [Edit] {
        [Edit(properties:PropertyChange(layer:"North",rgb:0x0000ff)),
         Edit(properties:PropertyChange(layer:"Trim",rgb:0xff0000)),
         Edit(properties:PropertyChange(layer:"Parts",rgb:0x00ff00))]
    }

    private func check(_ d: Drawing,_ expected: [UInt32],paint: Bool) {
        let lines = d.lines.filter { $0.kind == "BLOCK_LINE" }
        XCTAssertEqual(lines.count,expected.count*4)
        XCTAssertEqual(d.labels.compactMap { $0.rgb },expected)
        XCTAssertEqual(d.faces.compactMap { $0.rgb },expected)
        if paint {
            XCTAssertEqual(d.hatches.map { $0.firstRGB },expected)
            XCTAssertEqual(d.hatches.map { $0.lastRGB },expected)
        }
        guard lines.count == expected.count*4 else { return }
        for (i,color) in expected.enumerated() {
            let j = 4*i
            XCTAssertEqual(lines[j].layer,"Parts")
            XCTAssertEqual(lines[j].rgb,color)
            XCTAssertNil(lines[j+1].rgb)
            XCTAssertEqual(lines[j+1].layer,"Parts")
            XCTAssertEqual(lines[j+2].rgb,color)
            XCTAssertEqual(lines[j+3].rgb,0xffff00)
        }
    }

    func testNestedLayerColorRoundTrip() async throws {
        for (name,ext) in [("BlockColors","dwg"),("BlockPaint","dxf")] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext))
            let (item,base) = try await Library.shared.importFile(url)
            let paint = ext == "dxf"
            check(base,original,paint:paint)
            _ = try await Library.shared.save(History(done:colors),item:item,source:base)
            let edited = try await Library.shared.open(item)
            check(edited,revised,paint:paint)
            XCTAssertEqual(edited.layerInfo["Parts"]?.rgb,0x00ff00)
            check(try edited.replay(History()),original,paint:paint)
            check(base,original,paint:paint)
            let copy = try await Library.shared.export(item,scene:edited,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let reopened = try Drawing.load(temp)
            check(reopened,revised,paint:paint)
            let again = Edit(properties:PropertyChange(layer:"South",rgb:0xffffff))
            var updated = revised
            updated[2] = 0xffffff
            check(try reopened.replay(History(done:[again])),updated,paint:paint)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if paint { try storeHatchProbe(copy.bytes,"block-colors") }
        }
    }

    func testRecolorAfterArrayAndTransform() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"BlockPaint",withExtension:"dxf"))
        let base = try Drawing.load(url)
        let source = base.arrayObject(try XCTUnwrap(base.lines.first))
        let root = try XCTUnwrap(source.block)
        let change = BlockEdit(definition:base.blocks[root].definition,path:[source.id],
                               member:nil,dx:2,dy:0,degrees:0,scale:1)
        for linked in [false,true] {
            let grid = try LinePattern(linked:linked,count:2,rows:1,dx:150).prepared(previous:nil)
            let start = [Edit(block:change),Edit(source:source.id,pattern:grid)]
            let edited = try base.replay(History(done:start+colors))
            check(edited,revised+Array(revised.prefix(2)),paint:true)
            let undone = try edited.replay(History(done:start,redo:colors))
            check(undone,original+Array(original.prefix(2)),paint:true)
        }
    }
}
