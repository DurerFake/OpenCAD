import XCTest
@testable import OpenCAD

final class SplineTests: XCTestCase {
    func testDefinitions() throws {
        for bad in ["FIT 0,0 0,0 5,0","CV 3 0,0 1,1 2,0","CV 2 0,0 1,1,0 2,0",
                    "CV 2 @1,0 2,1 3,0","FIT 0,0 1,2 0,0"] {
            XCTAssertThrowsError(try CADSpline.parse("SPLINE "+bad,layer:"0"))
        }
        let quarter = try CADSpline.parse("SPLINE CV 2 10,0 @0,10,0.7071067811865476 @-10,0",layer:"0")
        let edges = try quarter.geometry()
        XCTAssertEqual(edges.count,96)
        for edge in edges { XCTAssertEqual(hypot(edge.b.x,edge.b.y),10,accuracy:1e-10) }
        let bad = CADSpline(id:1,layer:"0",degree:2,controls:quarter.controls,
                            knots:[0,0,0,1,2,2],weights:nil)
        XCTAssertThrowsError(try bad.geometry())
        let fit = try CADSpline.parse("SPLINE 200,0 @10,10 @10,-10",layer:"0")
        let lines = try fit.geometry()
        XCTAssertEqual(lines.count,192)
        XCTAssertEqual(lines[95].b,SIMD3<Double>(210,10,0))
        XCTAssertEqual(lines[47].b.y,6.875,accuracy:1e-10)
    }

    func testNativeCopies() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let original = try Data(contentsOf:url)
            let (item,d) = try await Library.shared.importFile(url)
            let base = try CADSpline.parse("SPLINE CV 2 10,0 10,8 0,10",layer:"Walls")
            var quarter = base
            quarter.controls[1].y = 10
            quarter.weights = [1,sqrt(0.5),1]
            let cubic = try CADSpline.parse("SPLINE CV 3 0,0 10,20 20,0 30,10 40,5",layer:"Walls")
            let fit = try CADSpline.parse("SPLINE FIT 200,0 210,10 220,0",layer:"Walls")
            let changes = [base,cubic,fit,quarter].map { Edit(spline:$0) }
            _ = try await Library.shared.save(History(done:changes),item:item,source:d)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.splines[base.id],quarter)
            let undo = try scene.replay(History(done:Array(changes.dropLast())))
            XCTAssertEqual(undo.splines[base.id],base)
            let output = try await Library.shared.export(item,scene:scene,target:ext)
            XCTAssertEqual(try Data(contentsOf:url),original)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try output.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            let actual = check.splines.values.sorted { $0.controls.count < $1.controls.count }
            XCTAssertEqual(actual.count,3)
            for (source,read) in zip([quarter,cubic,fit],actual) {
                var expected = source
                expected.id = read.id
                XCTAssertEqual(read,expected)
                XCTAssertThrowsError(try check.replay(History(done:[Edit(spline:read)])))
            }
            if ext == "dxf" { try storeHatchProbe(output.bytes,"spline-new") }
        }
    }
}
