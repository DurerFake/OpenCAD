import XCTest
import simd
@testable import OpenCAD

final class BlockSplineTests: XCTestCase {
    typealias P = SIMD3<Double>

    private func load(_ ext: String) throws -> Drawing {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Bends",withExtension:ext))
        return try Drawing.load(url)
    }

    private func check(_ d: Drawing,count: Int) throws {
        XCTAssertTrue(d.splines.isEmpty)
        XCTAssertTrue(d.baseSplines.isEmpty)
        XCTAssertTrue(d.hasBlockSplines)
        XCTAssertEqual(d.blocks.flatMap { $0.splines.values }.count,count)
        XCTAssertEqual(d.lines.count,96*count)
        let id = try XCTUnwrap(d.lines.first?.id)
        for i in 0..<count {
            let line = d.lines[i*96]
            XCTAssertEqual(id,line.id)
            let spline = try XCTUnwrap(d.measurementSpline(line))
            XCTAssertEqual(spline.weights,[1,2,1])
            let span = try XCTUnwrap(SplineSpan.extract(spline).first)
            for j in 0..<96 {
                let expected = span.point(Double(j)/96)
                XCTAssertLessThan(simd_distance(expected,d.lines[i*96+j].a),1e-8)
            }
        }
    }

    func testRepeatedHandlesAndLayerVisibility() throws {
        for ext in ["dxf","dwg"] {
            let d = try load(ext)
            try check(d,count:3)
            let camera = Camera()
            let size = CGSize(width:390,height:610)
            var m = Measurement(mode:.length,target:.curves)
            func tap(_ i: Int,_ hidden: Set<String> = []) {
                let screen = camera.screen(d.lines[i].a,in:d,size:size)
                m.tap(screen,camera:camera,drawing:d,size:size,hidden:hidden)
            }
            tap(48,["Assembly"])
            XCTAssertNil(m.curved.first)
            tap(48)
            XCTAssertEqual(m.curved.first?.range,0..<96)
            tap(144,["Guide"])
            XCTAssertNil(m.curved.second)
            tap(144)
            XCTAssertEqual(m.curved.second?.range,96..<192)
            XCTAssertEqual(try XCTUnwrap(m.curved.reading).pair.distance,16,accuracy:1e-7)
            for i in [0,95,96,191,192,287] {
                let p = i%96 == 0 ? d.lines[i].a : d.lines[i].b
                let hit = camera.nearest(camera.screen(p,in:d,size:size),in:d,size:size,hidden:[])
                XCTAssertEqual(hit,p)
            }
        }
    }

    func testInstanceAllArrayAndUndo() throws {
        for ext in ["dxf","dwg"] {
            let d = try load(ext)
            let root = d.arrayObject(try XCTUnwrap(d.lines.first))
            let i = try XCTUnwrap(root.block)
            let node = d.blocks[i]
            let one = BlockEdit(definition:node.definition,path:[root.id],member:nil,
                                dx:4,dy:0,degrees:0,scale:1)
            let moved = try d.replay(History(done:[Edit(block:one)]))
            try check(moved,count:3)
            XCTAssertEqual(moved.lines[0].a.x,6,accuracy:1e-8)
            XCTAssertEqual(moved.lines[96].a,d.lines[96].a)
            let all = BlockEdit(definition:node.definition,path:nil,member:nil,
                                dx:3,dy:2,degrees:22,scale:1.5)
            let rotated = try moved.replay(History(done:[Edit(block:one),Edit(block:all)]))
            try check(rotated,count:3)
            XCTAssertNotEqual(rotated.lines[96].a,d.lines[96].a)
            for linked in [false,true] {
                let grid = try LinePattern(linked:linked,count:2,rows:1,dx:120).prepared(previous:nil)
                let array = try d.replay(History(done:[Edit(source:root.id,pattern:grid)]))
                try check(array,count:4)
                XCTAssertEqual(array.lines[288].a.x,122,accuracy:1e-8)
            }
            let undone = try rotated.replay(History())
            try check(undone,count:3)
            XCTAssertEqual(undone.lines.first?.a,d.lines.first?.a)
        }
    }
}
