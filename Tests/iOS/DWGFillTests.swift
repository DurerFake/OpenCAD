import XCTest
@testable import OpenCAD

final class DWGFillTests: XCTestCase {
    func testEraseBetweenHatchAndLinkedCircleOrAtTail() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Gasket",withExtension:"dwg"))
        let (item,drawing) = try await Library.shared.importFile(url)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:file) }
        XCTAssertThrowsError(try drawing.replay(History(done:[Edit(removing:[0x30,0x32])])))
        var hole = try XCTUnwrap(CurveEdit(in:drawing,id:0x30))
        hole.radius = 7
        let trim = History(done:[Edit(curve:hole),Edit(removing:[0x32,0x33,0x34])])
        _ = try await Library.shared.save(trim,item:item,source:drawing)
        let saved = try await Library.shared.open(item)
        let shortened = try await Library.shared.export(item,scene:saved,target:"dwg")
        try shortened.bytes.write(to:file)
        let (tail,result) = try await Library.shared.importFile(file)
        XCTAssertEqual(Set(result.circles.keys),[0x2f,0x30])
        XCTAssertTrue(result.polylines.isEmpty)
        XCTAssertEqual(result.hatches.first?.original?.links,[0x2f,0x30])
        XCTAssertEqual(result.hatches.first?.original?.verifiedReactors,true)
        XCTAssertEqual(result.circles[0x30]?.radius,7)
        let line = Edit(create:try Primitive("LINE 40,0 50,0",layer:"0"))
        let extended = try result.replay(History(done:[line]))
        let appended = try await Library.shared.export(tail,scene:extended,target:"dwg")
        try appended.bytes.write(to:file)
        let read = try Drawing.load(file)
        XCTAssertEqual(read.hatches.first?.original?.links,[0x2f,0x30])
        XCTAssertTrue(read.lines.contains { $0.kind == "LINE" && $0.a.x == 40 && $0.b.x == 50 && $0.id > 0x34 })

        var solid = HatchSpec(style:.solid)
        solid.selectColor(30,layerRGB:0)
        let newFill = Edit(hatch:HatchChange(boundary:0x33,spec:solid))
        let two = try drawing.replay(History(done:[newFill]))
        let both = try await Library.shared.export(item,scene:two,target:"dwg")
        try both.bytes.write(to:file)
        let (adjacent,base) = try await Library.shared.importFile(file)
        XCTAssertThrowsError(try base.replay(History(done:[Edit(removing:[0x32,0x33])])))
        let gap = try base.replay(History(done:[Edit(removing:[0x32])]))
        let output = try await Library.shared.export(adjacent,scene:gap,target:"dwg")
        try output.bytes.write(to:file)
        let reopened = try Drawing.load(file)
        XCTAssertNil(reopened.circles[0x32])
        XCTAssertEqual(reopened.hatches.count,2)
        XCTAssertTrue(reopened.hatches.allSatisfy { $0.original?.verifiedReactors == true })
        XCTAssertEqual(reopened.hatches.last?.original?.links,[0x33])
        XCTAssertEqual(reopened.polylines[0x34]?.vertices,drawing.polylines[0x34]?.vertices)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        XCTAssertEqual(try Data(contentsOf:adjacent.url),both.bytes)
    }

    func testCopyBoundaryWithoutDuplicatingAssociation() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Gasket",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:file) }
        var hole = try XCTUnwrap(CurveEdit(in:base,id:0x30))
        hole.center.x = 3
        hole.radius = 7
        for linked in [false,true] {
            let spec = try LinePattern(linked:linked,count:3,rows:1,dx:100).prepared(previous:nil)
            let scene = try base.replay(History(done:[Edit(curve:hole),Edit(source:hole.id,pattern:spec)]))
            if linked { XCTAssertThrowsError(try scene.copyActions(snapshotArrays:false)) }
            let output = try await Library.shared.export(item,scene:scene,target:"dwg",snapshotArrays:linked)
            try output.bytes.write(to:file)
            let (again,read) = try await Library.shared.importFile(file)
            XCTAssertEqual(read.hatches.count,1)
            XCTAssertEqual(read.hatches.first?.original?.links,[0x2f,0x30])
            XCTAssertEqual(read.hatches.first?.original?.verifiedReactors,true)
            XCTAssertEqual(read.circles.count,base.circles.count+2)
            XCTAssertTrue(read.circles.values.contains { $0.center.x == 203 && $0.radius == 7 })
            let id = try XCTUnwrap(read.circles.first { $0.value.center.x == 103 && $0.value.radius == 7 }?.key)
            var detached = try XCTUnwrap(CurveEdit(in:read,id:id))
            detached.radius = 10
            let revised = try read.replay(History(done:[Edit(curve:detached)]))
            let copy = try await Library.shared.export(again,scene:revised,target:"dwg")
            try copy.bytes.write(to:file)
            let check = try Drawing.load(file)
            XCTAssertEqual(check.circles[id]?.radius,10)
            XCTAssertEqual(check.circles[hole.id]?.radius,7)
            XCTAssertEqual(check.hatches.first?.area,read.hatches.first?.area)
            XCTAssertEqual(check.hatches.first?.original?.links,[0x2f,0x30])
            XCTAssertEqual(scene.patterns.isEmpty,!linked)
        }
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testIndependentGeometryAlongsideExistingHatch() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Gasket",withExtension:"dwg"))
        let (item,drawing) = try await Library.shared.importFile(url)
        let fill = try XCTUnwrap(drawing.hatches.first?.original)
        var hole = try XCTUnwrap(CurveEdit(in:drawing,id:0x30))
        hole.center.x = 3
        hole.radius = 7
        let path = try Polyline.parse("PLINE 90,0 100,0 100,5 C",layer:"0")
        let curve = try CADSpline.parse("SPLINE CV 2 110,0 115,6 120,0",layer:"0")
        let additions = [
            Edit(create:try Primitive("LINE 40,2 48,7",layer:"0")),
            Edit(create:try Primitive("ARC 60,8 3 0 90",layer:"0")),
            Edit(create:try Primitive("CIRCLE 75,0 2",layer:"0")),
            Edit(poly:PolyChange(remove:[],add:[path])), Edit(spline:curve)
        ]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:file) }
        for reshape in [false,true] {
            let edits = reshape ? [Edit(curve:hole)] + additions : additions
            let scene = try drawing.replay(History(done:edits))
            let result = try await Library.shared.export(item,scene:scene,target:"dwg")
            try result.bytes.write(to:file)
            let checked = try Drawing.load(file)
            let source = try XCTUnwrap(checked.hatches.first?.original)
            XCTAssertEqual(source.id,fill.id)
            XCTAssertEqual(source.links,fill.links)
            XCTAssertTrue(source.verifiedReactors)
            XCTAssertEqual(checked.circles[0x30],scene.circles[0x30])
            XCTAssertTrue(checked.lines.contains { $0.kind == "LINE" && $0.a.x == 40 && $0.b.y == 7 })
            XCTAssertTrue(checked.arcs.values.contains { $0.center.x == 60 && $0.radius == 3 })
            XCTAssertTrue(checked.circles.values.contains { $0.center.x == 75 && $0.radius == 2 })
            XCTAssertTrue(checked.polylines.values.contains { $0.vertices == path.vertices })
            XCTAssertEqual(checked.splines.count,drawing.splines.count+1)
            if !reshape {
                let (copy,reopened) = try await Library.shared.importFile(file)
                try await reviseIndependentGeometry(copy,reopened,file)
                XCTAssertEqual(try Data(contentsOf:copy.url),result.bytes)
            }
        }
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    private func reviseIndependentGeometry(_ item: Project,_ base: Drawing,_ file: URL) async throws {
        let line = try XCTUnwrap(base.lines.first { $0.kind == "LINE" && $0.a.x == 40 })
        let copies = try base.replay(History(done:[try Edit(id:line.id,command:"COPY @100,0"),
                                                    try Edit(id:line.id,command:"OFFSET 5")]))
        let duplicates = try await Library.shared.export(item,scene:copies,target:"dwg")
        try duplicates.bytes.write(to:file)
        let read = try Drawing.load(file)
        XCTAssertEqual(read.lines.filter { $0.kind == "LINE" }.count,base.lines.filter { $0.kind == "LINE" }.count+2)
        XCTAssertEqual(read.hatches.first?.original?.links,[0x2f,0x30])
        let move = try Edit(id:line.id,command:"MOVE @3,4")
        let arcID = try XCTUnwrap(base.arcs.first { $0.value.center.x == 60 }?.key)
        var arc = try XCTUnwrap(CurveEdit(in:base,id:arcID))
        arc.radius = 4
        var circle = try XCTUnwrap(CurveEdit(in:base,id:0x32))
        circle.center.x = 81
        var outline = try XCTUnwrap(base.polylines.values.first { $0.vertices.first?.point.x == 90 })
        outline.vertices[1].point.x = 102
        var spline = try XCTUnwrap(base.splines.values.first)
        spline.controls[1].y = 9
        var hole = try XCTUnwrap(CurveEdit(in:base,id:0x30))
        hole.radius = 7
        let independent = [move,Edit(curve:arc),Edit(curve:circle),
                           Edit(poly:PolyChange(remove:[outline.id],add:[outline])),
                           Edit(spline:spline,replacingOriginal:true)]
        for edits in [[move],independent,independent+[Edit(curve:hole)]] {
            let scene = try base.replay(History(done:edits))
            let output = try await Library.shared.export(item,scene:scene,target:"dwg")
            try output.bytes.write(to:file)
            let result = try Drawing.load(file)
            let shifted = try XCTUnwrap(result.lines.first { $0.id == line.id })
            XCTAssertEqual(shifted.a,SIMD3<Double>(43,6,0))
            XCTAssertEqual(shifted.b,SIMD3<Double>(51,11,0))
            XCTAssertEqual(result.circles,scene.circles)
            XCTAssertEqual(result.arcs,scene.arcs)
            XCTAssertEqual(result.polylines[outline.id]?.vertices,scene.polylines[outline.id]?.vertices)
            XCTAssertEqual(result.splines,scene.splines)
            XCTAssertEqual(result.hatches.first?.original?.links,[0x2f,0x30])
            XCTAssertEqual(result.hatches.first?.original?.verifiedReactors,true)
            XCTAssertEqual(result.hatches.first?.area,scene.hatches.first?.area)
        }
    }

    func testAddThenReviseMixedBoundaries() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        let path = try Polyline.parse("PLINE 200,0,0.25 260,0 260,50 200,50 C",layer:"Walls")
        let add = Edit(poly:PolyChange(remove:[],add:[path]))
        let hole = Edit(create:try Primitive("CIRCLE 230,25 6",layer:"Walls"))
        var pattern = HatchSpec(style:.pat,angle:0,pattern:"*DASH\n0,0,0,0,6,3,-2",holes:[hole.id])
        pattern.selectColor(30,layerRGB:0)
        var solid = HatchSpec(style:.solid)
        solid.selectColor(256,layerRGB:try XCTUnwrap(base.layerInfo["Symbols"]?.rgb))
        let history = History(done:[add,hole,Edit(hatch:HatchChange(boundary:path.id,spec:pattern)),
                                    Edit(hatch:HatchChange(boundary:0x40,spec:solid))])
        _ = try await Library.shared.save(history,item:item,source:base)
        let scene = try await Library.shared.open(item)
        let first = try await Library.shared.export(item,scene:scene,target:"dwg")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:file) }
        try first.bytes.write(to:file)
        let (second,read) = try await Library.shared.importFile(file)
        XCTAssertEqual(read.hatches.count,2)
        XCTAssertTrue(read.hatches.allSatisfy { $0.original?.verifiedReactors == true })
        let ring = try XCTUnwrap(read.hatches.first { $0.original?.links.count == 2 })
        let links = try XCTUnwrap(ring.original?.links)
        XCTAssertEqual(ring.rows.first?.dashes,[3,-2])
        XCTAssertEqual(ring.original?.spec.colorIndex,30)
        XCTAssertTrue(read.hatches.contains { $0.original?.links == [0x40] && $0.followsLayer })
        var outline = try XCTUnwrap(read.polylines[links[0]])
        outline.vertices[1].point.x = 265
        outline.vertices[0].bulge = -0.1
        var inner = try XCTUnwrap(CurveEdit(in:read,id:links[1]))
        inner.center.x = 231
        inner.radius = 7
        let painted = try read.replay(History(done:[
            Edit(properties:PropertyChange(object:links[0],layer:"Grid",rgb:0xff0000,aci:1)),
            Edit(properties:PropertyChange(object:links[1],layer:"Grid",rgb:0x0000ff,aci:5)),
            Edit(properties:PropertyChange(layer:"Symbols",rgb:0xffff00,locked:true,aci:2))
        ]))
        let styled = try await Library.shared.export(second,scene:painted,target:"dwg")
        try styled.bytes.write(to:file)
        let restored = try Drawing.load(file)
        XCTAssertEqual(restored.polylines[links[0]]?.layer,"Grid")
        XCTAssertEqual(restored.polylines[links[0]]?.rgb,0xff0000)
        XCTAssertEqual(restored.polylines[links[0]]?.vertices,read.polylines[links[0]]?.vertices)
        XCTAssertEqual(restored.hatches.first { $0.original?.links == links }?.layer,"Walls")
        XCTAssertEqual(restored.hatches.first { $0.followsLayer }?.firstRGB,0xffff00)
        XCTAssertTrue(restored.hatches.allSatisfy { $0.original?.verifiedReactors == true })
        let array = try LinePattern(linked:false,count:2,rows:1,dx:100).prepared(previous:nil)
        let duplicated = try read.replay(History(done:[Edit(source:outline.id,pattern:array)]))
        let duplicateFile = try await Library.shared.export(second,scene:duplicated,target:"dwg")
        try duplicateFile.bytes.write(to:file)
        let detached = try Drawing.load(file)
        XCTAssertEqual(detached.polylines.count,read.polylines.count+1)
        XCTAssertEqual(detached.hatches.count,read.hatches.count)
        XCTAssertTrue(detached.hatches.contains { $0.original?.links == links })
        XCTAssertTrue(detached.polylines.values.contains { $0.vertices.first?.point.x == 300 && $0.vertices.first?.bulge == 0.25 })
        let reshape = Edit(poly:PolyChange(remove:[outline.id],add:[outline]))
        let revised = try read.replay(History(done:[reshape,Edit(curve:inner)]))
        let result = try await Library.shared.export(second,scene:revised,target:"dwg")
        try result.bytes.write(to:file)
        let (third,check) = try await Library.shared.importFile(file)
        let updated = try XCTUnwrap(check.hatches.first { $0.original?.links == links })
        XCTAssertEqual(updated.original?.id,ring.original?.id)
        XCTAssertTrue(updated.original?.verifiedReactors == true)
        XCTAssertEqual(updated.original?.outer.vertices,outline.vertices)
        XCTAssertEqual(check.circles[links[1]]?.radius,7)
        XCTAssertEqual(check.circles[links[1]]?.center.x,231)
        XCTAssertNotEqual(updated.area,ring.area)
        let circle = Edit(create:try Primitive("CIRCLE 310,25 5",layer:"Walls"))
        var nextSpec = HatchSpec(style:.solid)
        nextSpec.selectColor(5,layerRGB:0)
        let next = Edit(hatch:HatchChange(boundary:circle.id,spec:nextSpec))
        let expanded = try check.replay(History(done:[circle,next]))
        let more = try await Library.shared.export(third,scene:expanded,target:"dwg")
        try more.bytes.write(to:file)
        let finalScene = try Drawing.load(file)
        XCTAssertEqual(finalScene.hatches.count,3)
        XCTAssertTrue(finalScene.hatches.allSatisfy { $0.original?.verifiedReactors == true })
        XCTAssertEqual(finalScene.hatches.first { $0.original?.links == links }?.area,updated.area)
        XCTAssertEqual(finalScene.hatches.last?.original?.spec.colorIndex,5)
        XCTAssertEqual(try Data(contentsOf:second.url),first.bytes)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testRejectLossyColorGradientAndSharedReactor() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,base) = try await Library.shared.importFile(url)
        let box = Edit(create:try Primitive("RECTANG 200,0 260,50",layer:"Walls"))
        let hole = Edit(create:try Primitive("CIRCLE 230,25 6",layer:"Walls"))
        var spec = HatchSpec(style:.grid,holes:[hole.id])
        spec.selectColor(5,layerRGB:0)
        var gradient = spec
        gradient.style = .gradient
        let custom = HatchSpec(style:.solid,firstRGB:0x123456)
        var other = HatchSpec(style:.solid)
        other.selectColor(1,layerRGB:0)
        let first = Edit(hatch:HatchChange(boundary:box.id,spec:spec))
        let second = Edit(hatch:HatchChange(boundary:hole.id,spec:other))
        for edits in [[first,second],[Edit(hatch:HatchChange(boundary:box.id,spec:gradient))],
                      [Edit(hatch:HatchChange(boundary:box.id,spec:custom))]] {
            let state = try base.replay(History(done:[box,hole]+edits))
            do {
                _ = try await Library.shared.export(item,scene:state,target:"dwg")
                XCTFail("Unsafe hatch export succeeded")
            } catch is CADFailure {}
        }
        let safe = try base.replay(History(done:[box,hole,first]))
        let output = try await Library.shared.export(item,scene:safe,target:"dwg")
        XCTAssertGreaterThan(output.bytes.count,try Data(contentsOf:url).count)
    }
}
