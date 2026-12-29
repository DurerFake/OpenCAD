import XCTest
import simd
@testable import OpenCAD

final class GroupAlignmentTests: XCTestCase {
    typealias P = SIMD3<Double>
    typealias XY = SIMD2<Double>

    func testOnePairRigidScaledAndInvalid() throws {
        let line = Segment(id:5,layer:"A",kind:"LINE",a:P(1,1,3),b:P(4,5,3))
        let d = Drawing()
        d.base = [line]
        d.lines = [line]
        func change(_ command: String) throws -> GroupTransform {
            let edit = try GroupTransform.edit(command,group:[line],drawing:d)
            return try XCTUnwrap(edit.group)
        }
        let move = try change("align 1,1 7,-1")
        XCTAssertEqual(try move.point(line.b),P(10,3,3))
        let rotate = try change("ALIGN 1,1 7,-1 4,5 15,-7 N")
        XCTAssertEqual(try rotate.point(line.a),P(7,-1,3))
        XCTAssertLessThan(simd_distance(try rotate.point(line.b),P(11,-4,3)),1e-10)
        let scaled = try change("ALIGN 1,1 7,-1 4,5 15,-7 YES")
        XCTAssertLessThan(simd_distance(try scaled.point(line.b),P(15,-7,3)),1e-10)
        let reverse = try change("ALIGN 1,1 1,1 4,5 -2,-3")
        XCTAssertLessThan(simd_distance(try reverse.point(line.b),P(-2,-3,3)),1e-10)
        for args in ["","0,0","0,0 1,0 Y","0,0 0,0","0,0 1,1 0,0 2,2","0,0 1,1 2,2 1,1",
                     "nan,1 1,1","0,0 1,1 2,2 inf,0","0,0 1,1 2,2 3,3 junk","0,0 1,1 2,2"] {
            XCTAssertThrowsError(try change("ALIGN "+args))
        }
        d.layerInfo["A"] = LayerInfo(rgb:0,off:false,frozen:false,locked:true)
        XCTAssertThrowsError(try change("ALIGN 1,1 2,3"))
    }

    func testPickReferencePoints() throws {
        let d = Drawing()
        d.lines = [Segment(id:1,layer:"A",kind:"LINE",a:P(0,0,4),b:P(10,0,4))]
        d.fit()
        let camera = Camera(zoom:1.1)
        let size = CGSize(width:390,height:560)
        let screen = camera.screen(P(5,0,4),in:d,size:size)
        func hit(_ z: Double,_ hidden: Set<String>,_ snap: SnapKind?) throws -> XY {
            try camera.alignmentPoint(screen,in:d,size:size,hidden:hidden,elevation:z,snap:snap)
        }
        XCTAssertEqual(try hit(4,[],.midpoint),XY(5,0))
        XCTAssertEqual(try hit(4,[],nil),XY(5,0))
        XCTAssertThrowsError(try hit(0,[],.midpoint))
        XCTAssertThrowsError(try hit(4,["A"],.midpoint))
        XCTAssertThrowsError(try Camera(yaw:1).alignmentPoint(screen,in:d,size:size,hidden:[],elevation:4,snap:nil))
    }

    func testMixedAlignmentRoundTrip() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let group = d.arrayObjects([0x3a,0x3b,0x40]).values.sorted { $0.id < $1.id }
            XCTAssertEqual(group.count,3)
            let guide = AlignmentGuide(points:[.zero,XY(250,20),XY(10,0),XY(250,40)],scale:true)
            let align = try GroupTransform.edit(guide.command,group:group,drawing:d)
            _ = try await Library.shared.save(History(done:[align]),item:item,source:d)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.history.done.count,1)
            XCTAssertEqual(scene.circles[0x40]?.center,P(110,170,0))
            XCTAssertEqual(scene.circles[0x40]?.radius,12)
            XCTAssertEqual(scene.lines.first { $0.id == 0x3b }?.a,P(250,80,0))
            let undo = try scene.replay(History(redo:[align]))
            XCTAssertEqual(undo.polylines,d.polylines)
            XCTAssertEqual(undo.circles,d.circles)
            let copy = try await Library.shared.export(item,scene:scene,target:ext)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:file) }
            try copy.bytes.write(to:file)
            let reopened = try Drawing.load(file)
            XCTAssertEqual(reopened.polylines,scene.polylines)
            XCTAssertEqual(reopened.circles,scene.circles)
            XCTAssertEqual(reopened.lines.first { $0.id == 0x3b }?.b,P(130,80,0))
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"aligned") }
        }
    }
}
