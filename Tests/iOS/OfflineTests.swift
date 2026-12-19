import XCTest
@testable import OpenCAD

final class OfflineTests: XCTestCase {
    func testImportsAndRecovery() async throws {
        for ext in ["dwg", "dxf"] {
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource:"Studio",withExtension:ext))
            let original = try Data(contentsOf:url)
            let (project,drawing) = try await Library.shared.importFile(url)
            XCTAssertEqual(drawing.lines.count,661)
            XCTAssertTrue(drawing.labels.contains { $0.text == "OpenCAD" && $0.layer == "Symbols" })
            XCTAssertTrue(drawing.omissions.isEmpty)
            let line = try XCTUnwrap(drawing.lines.first { $0.kind == "LINE" && $0.layer == "Walls" })
            XCTAssertThrowsError(try Move(id:line.id,command:"MOVE @nan,0"))
            let move = try Move(id:line.id,command:"MOVE @120,0")
            var state = History()
            state.done.append(move)
            _ = try await Library.shared.save(state,item:project,source:drawing)
            let note = Mark(id:UUID(),tool:.label,points:[.init(12,18)],text:"核对墙线")
            try await Library.shared.persist([note],for:project)
            let loaded = try await Library.shared.open(project)
            let after = try XCTUnwrap(loaded.lines.first { $0.id == line.id })
            XCTAssertEqual(after.a.x,line.a.x+120,accuracy:1e-8)
            XCTAssertEqual(after.b.y,line.b.y,accuracy:1e-8)
            let notes = try await Library.shared.notes(for:project)
            XCTAssertEqual(notes.first?.text,note.text)
            var undo = loaded.history
            undo.redo.append(undo.done.removeLast())
            let restored = try await Library.shared.save(undo,item:project,source:loaded)
            XCTAssertEqual(restored.lines.first { $0.id == line.id }?.a,line.a)
            XCTAssertEqual(try Data(contentsOf:project.url),original)
            XCTAssertEqual(try Data(contentsOf:url),original)
        }
    }

    func testMeasurementsAndProjection() throws {
        var measurement = Measurement(mode:.length)
        measurement.select(.zero)
        measurement.select(.init(3,0,4))
        XCTAssertTrue(measurement.label.hasPrefix("5 "))
        var camera = Camera()
        camera.offset = CGSize(width:31,height:-12)
        camera.zoom = 2.5
        let size = CGSize(width:390,height:620)
        let d = Drawing()
        d.center = .init(123,45,0)
        d.extent = 100
        let p = SIMD3<Double>(110,42,0)
        let screen = camera.screen(p,in:d,size:size)
        let recovered = camera.model(screen,in:d,size:size)
        XCTAssertEqual(recovered.x,p.x,accuracy:1e-9)
        XCTAssertEqual(recovered.y,p.y,accuracy:1e-9)
    }
}
