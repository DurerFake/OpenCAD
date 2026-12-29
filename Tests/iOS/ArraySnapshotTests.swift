import XCTest
import simd
@testable import OpenCAD

final class ArraySnapshotTests: XCTestCase {
    private func file(_ name: String,_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext))
    }

    private func reopen(_ copy: CADCopy,_ ext: String) throws -> Drawing {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
        defer { try? FileManager.default.removeItem(at:url) }
        try copy.bytes.write(to:url)
        return try Drawing.load(url)
    }

    func testLatestGridAndPathSnapshotWithoutChangingHistory() async throws {
        for ext in ["dwg","dxf"] {
            let url = try file("Studio",ext)
            let (item,d) = try await Library.shared.importFile(url)
            let first = try LinePattern(count:5,rows:4,dx:200,dy:150).prepared(previous:nil)
            let last = try LinePattern(count:5,rows:5,dx:200,dy:150).prepared(previous:first)
            let path = try LinePattern(mode:.path,count:3,vertices:[.init(200,0),.init(200,200)]).prepared(previous:nil)
            var circle = try XCTUnwrap(CurveEdit(in:d,id:0x40))
            circle.radius = 8
            let history = History(done:[Edit(source:0x40,pattern:path),Edit(source:0x3b,pattern:first),
                                        Edit(source:0x3b,pattern:last),Edit(curve:circle),
                                        try Edit(id:0x3b,command:"MOVE @5,0")],
                                  redo:[try Edit(id:0x3b,command:"MOVE @1,0")])
            _ = try await Library.shared.save(history,item:item,source:d)
            let live = try await Library.shared.open(item)
            XCTAssertThrowsError(try live.copyActions(snapshotArrays:false))
            let copy = try await Library.shared.export(item,scene:live,target:ext,snapshotArrays:true)
            let read = try reopen(copy,ext)
            XCTAssertFalse(copy.isOriginal)
            XCTAssertTrue(read.patterns.isEmpty && read.owners.isEmpty)
            XCTAssertEqual(read.lines.filter { $0.kind == "LINE" }.count,
                           d.lines.filter { $0.kind == "LINE" }.count+24)
            XCTAssertEqual(read.circles.count,d.circles.count+2)
            XCTAssertTrue(read.circles.values.contains(CADCircle(center:.init(275,270,0),radius:8)))
            XCTAssertTrue(read.lines.contains { $0.a == SIMD3(835,600,0) && $0.b == SIMD3(835,660,0) })
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            XCTAssertEqual(live.patterns[0x3b],last)
            let saved = try await Library.shared.open(item)
            XCTAssertEqual(saved.history.done.count,5)
            XCTAssertEqual(saved.history.redo.count,1)
            XCTAssertEqual(saved.owners.count,26)
            XCTAssertEqual(saved.patterns[0x40],path)
            var next = saved.history
            next.done.append(next.redo.removeLast())
            let resumed = try saved.replay(next)
            XCTAssertEqual(resumed.lines.first { $0.id == last.ids.last }?.a,SIMD3(836,600,0))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"arraySnapshot") }
        }
    }

    func testPolarBlockSnapshot() async throws {
        for ext in ["dwg","dxf"] {
            let (item,d) = try await Library.shared.importFile(file("Nested",ext))
            let source = d.arrayObject(d.lines[0])
            let spec = try LinePattern(mode:.polar,count:3,sweep:180).prepared(previous:nil)
            let live = try d.replay(History(done:[Edit(source:source.id,pattern:spec)]))
            let copy = try await Library.shared.export(item,scene:live,target:ext,snapshotArrays:true)
            let read = try reopen(copy,ext)
            XCTAssertEqual(read.blocks.count,8)
            XCTAssertEqual(read.blocks.filter { $0.parent == nil }.count,4)
            XCTAssertEqual(read.lines.count,live.lines.count)
            for (edge,expected) in zip(read.lines,live.lines) {
                XCTAssertLessThan(simd_distance(edge.a,expected.a),1e-8)
                XCTAssertLessThan(simd_distance(edge.b,expected.b),1e-8)
            }
            XCTAssertEqual(live.patterns[source.id],spec)
        }
    }

    func testConsentIsSeparateFromDimensions() async throws {
        let (item,d) = try await Library.shared.importFile(file("Studio","dxf"))
        let spec = try LinePattern(count:2,rows:1,dx:200).prepared(previous:nil)
        let dim = DimensionChange(line:0x3b,style:DimensionStyle(axis:.aligned,offset:3,height:1),slot:0)
        let live = try d.replay(History(done:[Edit(source:0x3b,pattern:spec),Edit(dimension:dim)]))
        for consent in [true,false] {
            do {
                _ = try await Library.shared.export(item,scene:live,target:"dxf",
                                                    snapshotDimensions:consent,snapshotArrays:!consent)
                XCTFail("Both permissions are required")
            } catch is CADFailure {}
        }
        let copy = try await Library.shared.export(item,scene:live,target:"dxf",
                                                   snapshotDimensions:true,snapshotArrays:true)
        try storeHatchProbe(copy.bytes,"arrayWithDimension")
        XCTAssertEqual(live.dimensions.count,1)
        XCTAssertEqual(live.owners.count,1)
    }

    func testRejectStaleMembersAndParameters() throws {
        let d = try Drawing.load(file("Studio","dxf"))
        var group = LinePattern(count:2,rows:1,dx:200)
        group.additional = [0x3a,0x3b]
        group = try group.prepared(previous:nil)
        let live = try d.replay(History(done:[Edit(source:0x40,pattern:group)]))
        XCTAssertEqual(try live.copyActions(snapshotArrays:true).count,2)
        live.patterns[0x40]?.dx = 1
        XCTAssertThrowsError(try live.copyActions(snapshotArrays:true))
        live.patterns[0x40] = group
        live.owners[group.ids[0]] = nil
        XCTAssertThrowsError(try live.copyActions(snapshotArrays:true))
        live.owners[group.ids[0]] = 0x40
        live.lines.removeAll { $0.id == group.ids[1] }
        XCTAssertThrowsError(try live.copyActions(snapshotArrays:true))
    }
}
