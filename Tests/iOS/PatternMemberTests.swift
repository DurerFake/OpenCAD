import XCTest
import simd
@testable import OpenCAD

final class PatternMemberTests: XCTestCase {
    private func sample(_ name: String,_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext))
    }

    func testResizeAndReorderMaintainCellIdentity() throws {
        var spec = LinePattern(count:3,rows:2)
        spec.additional = [11,12]
        spec = try spec.prepared(previous:nil)
        let omitted = spec.cell(at:10) // second row, second column, source 11
        spec.omitted = [omitted]
        var next = spec
        next.count = 4
        next.additional = [12,11]
        next = try next.prepared(previous:spec)
        XCTAssertEqual(next.cell(at:14),omitted)
        XCTAssertEqual(next.ids[14],spec.ids[10])
        XCTAssertEqual(next.ids[9],spec.ids[6])
        XCTAssertFalse(next.activeIndices.contains(14))
        XCTAssertEqual(Set(next.ids).count,21)
        let encoded = try JSONEncoder().encode(next)
        XCTAssertEqual(try JSONDecoder().decode(LinePattern.self,from:encoded),next)
        var shrunk = next
        shrunk.rows = 1
        XCTAssertNil(try shrunk.prepared(previous:next).omitted)
        next.omitted = nil
        XCTAssertTrue(next.activeIndices.contains(14))
    }

    func testPolarAndPathDoNotRedistribute() throws {
        let line = Segment(id:1,layer:"0",kind:"LINE",a:.init(5,0,0),b:.init(6,0,0))
        for mode in [PatternMode.polar,.path] {
            var spec = try LinePattern(mode:mode,count:5).prepared(previous:nil)
            let full = try spec.copies(of:line)
            spec.omitted = [spec.cell(at:0),spec.cell(at:2)]
            let kept = try spec.copies(of:line)
            XCTAssertEqual(kept.map { $0.id },[spec.ids[1],spec.ids[3]])
            XCTAssertEqual(kept.map { $0.a },[full[1].a,full[3].a])
            XCTAssertEqual(kept.map { $0.b },[full[1].b,full[3].b])
            spec.omitted = [PatternCell(row:0,column:0,member:0)]
            XCTAssertThrowsError(try spec.copies(of:line))
            spec.omitted = Set(spec.ids.indices.map { spec.cell(at:$0) })
            XCTAssertThrowsError(try spec.copies(of:line))
        }
    }

    func testSuppressedMixedCopiesRestoreAndExport() async throws {
        for ext in ["dwg","dxf"] {
            let url = try sample("Studio",ext)
            let (item,d) = try await Library.shared.importFile(url)
            var grid = LinePattern(count:3,rows:2,dx:200,dy:150)
            grid.additional = [0x3a,0x3b]
            grid = try grid.prepared(previous:nil)
            let removed = [0,2,9,10,11]
            grid.omitted = Set(removed.map { grid.cell(at:$0) })
            let move = try Edit(id:0x3b,command:"MOVE @5,0")
            var state = History(done:[Edit(source:0x40,pattern:grid),move])
            _ = try await Library.shared.save(state,item:item,source:d)
            let linked = try await Library.shared.open(item)
            XCTAssertEqual(linked.owners.count,10)
            XCTAssertEqual(linked.patterns[0x40],grid)
            for i in removed {
                XCTAssertNil(linked.owners[grid.ids[i]])
                XCTAssertFalse(linked.lines.contains { $0.id == grid.ids[i] })
            }
            XCTAssertEqual(linked.lines.first { $0.id == grid.ids[5] }?.a,.init(435,0,0))
            let copy = try await Library.shared.export(item,scene:linked,target:ext,snapshotArrays:true)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            XCTAssertEqual(check.polylines.count,d.polylines.count+4)
            XCTAssertEqual(check.circles.count,d.circles.count+3)
            XCTAssertFalse(check.circles.values.contains { $0.center == .init(275,70,0) })
            XCTAssertEqual(check.lines.filter { $0.kind == "LINE" }.count,d.lines.filter { $0.kind == "LINE" }.count+3)
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"skipped") }
            var restored = grid
            restored.omitted = nil
            restored = try restored.prepared(previous:grid)
            state.done.append(Edit(source:0x40,pattern:restored))
            let full = try linked.replay(state)
            XCTAssertEqual(full.owners.count,15)
            XCTAssertEqual(full.lines.first { $0.id == grid.ids[2] }?.a,.init(235,0,0))
            state.redo.append(state.done.removeLast())
            XCTAssertEqual(try full.replay(state).owners,linked.owners)
            grid.linked = false
            state.done.append(Edit(source:0x40,pattern:grid))
            state.redo.removeAll()
            let independent = try d.replay(state)
            XCTAssertTrue(independent.owners.isEmpty)
            let detached = try await Library.shared.export(item,scene:independent,target:ext)
            try detached.bytes.write(to:temp)
            XCTAssertEqual(try Drawing.load(temp).lines.count,check.lines.count)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testPickAndRestoreNestedBlock() async throws {
        let (item,d) = try await Library.shared.importFile(sample("Nested","dxf"))
        let source = d.arrayObject(d.lines[0])
        var spec = try LinePattern(count:3,rows:1,dx:100).prepared(previous:nil)
        spec.omitted = [spec.cell(at:0)]
        let map = try PatternMemberMap(spec:spec,group:[source],drawing:d)
        XCTAssertEqual(map.ranges.count,2)
        let camera = Camera()
        let size = CGSize(width:390,height:400)
        for i in map.ranges.indices {
            let line = map.scene.lines[map.ranges[i].lowerBound]
            let tap = camera.screen(line.a,in:map.scene,size:size)
            XCTAssertEqual(map.hit(tap,size:size,camera:camera),i)
        }
        let scene = try d.replay(History(done:[Edit(source:source.id,pattern:spec)]))
        XCTAssertEqual(scene.blocks.count,6)
        XCTAssertEqual(scene.lines.last?.a,d.lines[0].a+SIMD3(200,0,0))
        let copy = try await Library.shared.export(item,scene:scene,target:"dxf",snapshotArrays:true)
        XCTAssertFalse(copy.isOriginal)
    }
}
