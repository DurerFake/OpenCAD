import XCTest
@testable import OpenCAD

final class SplineTests: XCTestCase {
    func testSplineSeamContinuity() throws {
        let curve = try CADSpline.parse("SPLINE FIT 0,0 30,0 25,15 0,10 C",layer:"0")
        let edges = try curve.geometry()
        XCTAssertEqual(edges.count,384)
        XCTAssertEqual(edges.first?.a,edges.last?.b)
        XCTAssertEqual(edges[95].b,SIMD3<Double>(30,0,0))
        let p = curve.controls
        let start = (p[1]-p[0])/30.0
        let end = (p[12]-p[11])/10.0
        let a = (p[2]-p[1]*2+p[0])/900.0
        let b = (p[10]-p[11]*2+p[12])/100.0
        for i in 0..<3 {
            XCTAssertEqual(start[i],end[i],accuracy:1e-12)
            XCTAssertEqual(a[i],b[i],accuracy:1e-12)
        }
        var cv = try CADSpline.parse("SPLINE CV 2 0,0 30,0 20,15 0,10 C",layer:"0")
        XCTAssertEqual(cv.uniqueCount,4)
        cv.controls[0].x = -1
        XCTAssertThrowsError(try cv.validate())
        cv.synchronizeSeam()
        try cv.validate()
        for bad in ["FIT 0,0 1,0 C","FIT 0,0 1,0 0,0 C","FIT 0,0 1,0 1,1 P",
                    "CV 3 0,0 10,0 10,10 P","CV 2 0,0 10,0 0,0 P"] {
            XCTAssertThrowsError(try CADSpline.parse("SPLINE "+bad,layer:"0"))
        }
    }

    func testLoopSplineCopies() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let fit = try CADSpline.parse("SPLINE FIT 0,0 30,0 25,15 0,10 C",layer:"Walls")
            let periodic = try CADSpline.parse("SPLINE CV 3 0,0 30,0,2 30,10 0,10 P",layer:"Walls")
            XCTAssertEqual(periodic.uniqueCount,4)
            let history = History(done:[Edit(spline:fit),Edit(spline:periodic)])
            _ = try await Library.shared.save(history,item:item,source:d)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.splines[periodic.id],periodic)
            let output = try await Library.shared.export(item,scene:scene,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try output.bytes.write(to:temp)
            let (copy,base) = try await Library.shared.importFile(temp)
            XCTAssertEqual(base.splines.count,2)
            var loop = try XCTUnwrap(base.splines.values.first { $0.periodic })
            var ring = try XCTUnwrap(base.splines.values.first { !$0.periodic })
            XCTAssertEqual(loop.topology,3)
            XCTAssertEqual(ring.topology,1)
            loop.controls[1].y = -4
            loop.weights?[1] = 3
            XCTAssertThrowsError(try loop.validate())
            loop.synchronizeSeam()
            ring.controls[0].x = -1
            ring.synchronizeSeam()
            let edits = [Edit(spline:ring,replacingOriginal:true),Edit(spline:loop,replacingOriginal:true)]
            let revised = try base.replay(History(done:edits))
            XCTAssertEqual(try revised.replay(History()).splines,base.splines)
            let result = try await Library.shared.export(copy,scene:revised,target:ext)
            try result.bytes.write(to:temp)
            let final = try Drawing.load(temp)
            XCTAssertEqual(final.splines[ring.id],ring)
            XCTAssertEqual(final.splines[loop.id],loop)
            XCTAssertEqual(try Data(contentsOf:copy.url),output.bytes)
            if ext == "dxf" { try storeHatchProbe(result.bytes,"spline-loops") }
        }
    }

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

    func testSplinePickingAndLinkedTransforms() throws {
        let curve = try CADSpline.parse("SPLINE CV 2 10,0 10,10,0.5 0,10",layer:"0")
        let add = Edit(spline:curve)
        let drawing = try Drawing().replay(History(done:[add]))
        let camera = Camera(), size = CGSize(width:320,height:480)
        let point = camera.screen(drawing.lines[48].a,in:drawing,size:size)
        XCTAssertEqual(camera.pickLine(point,in:drawing,size:size,hidden:[],mode:.spline)?.id,curve.id)
        XCTAssertNil(camera.pickLine(point,in:drawing,size:size,hidden:["0"],mode:.spline))
        let line = drawing.lines[48]
        let rotate = try GroupTransform.edit("ROTATE 0,0 90",group:[line],drawing:drawing)
        let scale = try GroupTransform.edit("SCALE 0,0 2",group:[line],drawing:drawing)
        let grid = try LinePattern(count:2,rows:1,dx:30).prepared(previous:nil)
        let linked = Edit(source:curve.id,pattern:grid)
        let scene = try drawing.replay(History(done:[add,linked,rotate,scale]))
        XCTAssertEqual(scene.splines[curve.id]?.controls[1],SIMD3<Double>(-20,20,0))
        let member = try XCTUnwrap(scene.splines[grid.ids[0]])
        XCTAssertEqual(member.controls[1],SIMD3<Double>(10,20,0))
        XCTAssertEqual(member.weights,curve.weights)
        XCTAssertEqual(scene.owners[member.id],curve.id)
        XCTAssertThrowsError(try GroupTransform.edit("ERASE",group:[line],drawing:scene))
        let erase = try GroupTransform.edit("ERASE",group:[line],drawing:drawing)
        let empty = try drawing.replay(History(done:[add,erase]))
        XCTAssertTrue(empty.splines.isEmpty && empty.lines.isEmpty)
    }

    private func revise(_ temp: URL, ext: String) async throws {
        let (item,scene) = try await Library.shared.importFile(temp)
        let sorted = scene.splines.values.sorted { $0.controls.count < $1.controls.count }
        guard sorted.count == 3 else { XCTFail("Missing original splines"); return }
        var quarter = sorted[0], cubic = sorted[1]
        let fit = sorted[2]
        quarter.controls[1].x = 13
        cubic.weights = [1,2,1,1,1]
        let source = try XCTUnwrap(scene.lines.first { $0.id == quarter.id })
        let last = try XCTUnwrap(scene.lines.first { $0.id == fit.id })
        let move = try GroupTransform.edit("MOVE @5,-3",group:[source],drawing:scene)
        let copy = try GroupTransform.edit("COPY @50,0",group:[source],drawing:scene)
        let erase = try GroupTransform.edit("ERASE",group:[last],drawing:scene)
        let edits = [Edit(spline:quarter,replacingOriginal:true),Edit(spline:cubic,replacingOriginal:true),move,copy,erase]
        _ = try await Library.shared.save(History(done:edits),item:item,source:scene)
        let reopened = try await Library.shared.open(item)
        XCTAssertEqual(reopened.splines[quarter.id]?.controls[1],SIMD3<Double>(18,7,0))
        let result = try await Library.shared.export(item,scene:reopened,target:ext)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
        defer { try? FileManager.default.removeItem(at:url) }
        try result.bytes.write(to:url)
        let check = try Drawing.load(url)
        XCTAssertEqual(check.splines.count,3)
        XCTAssertEqual(check.splines[cubic.id],cubic)
        XCTAssertEqual(check.splines[quarter.id],reopened.splines[quarter.id])
        XCTAssertNil(check.splines[fit.id])
        XCTAssertTrue(check.splines.values.contains { $0.controls[1] == SIMD3<Double>(68,7,0) && $0.weights == quarter.weights })
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:temp))
        let undo = try reopened.replay(History())
        XCTAssertEqual(undo.splines,scene.splines)
        if ext == "dxf" { try storeHatchProbe(result.bytes,"spline-revised") }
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
            try await revise(temp,ext:ext)
        }
    }
}
