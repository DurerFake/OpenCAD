import XCTest
@testable import OpenCAD

final class OrdinateTests: XCTestCase {
    func testSignedOffsetsAndInvalidInput() throws {
        let line = Segment(id:1,layer:"0",kind:"LINE",a:.init(2,5,3),b:.init(-7,4,3))
        let base = DimensionStyle(offset:2,height:1,prefix:"X=")
        let style = try base.applying("dimordinate x end @5,4 -3 1 2",kind:"LINE")
        let result = try style.geometry(line)
        XCTAssertEqual(result.label.text,"X=-12.00")
        XCTAssertEqual(result.edges[0].a,line.b)
        XCTAssertEqual(result.edges[0].b,.init(-7,1,3))
        XCTAssertEqual(result.label.angle,Double.pi/2)
        let zero = try base.applying("DIMORDINATE X START @2.001,4 3",kind:"LINE")
        XCTAssertEqual(try zero.geometry(line).label.text,"X=0.00")
        for input in ["X CENTER 5","Y @NaN,0 3","X @4, 3","X START @3,4,5 3","Y 0","Z 5"] {
            XCTAssertThrowsError(try base.applying("DIMORDINATE "+input,kind:"LINE"))
        }
        XCTAssertThrowsError(try base.applying("DIMORDINATE Y START 4",kind:"CIRCLE"))
        var bad = style
        bad.datum = .init(0,.infinity)
        XCTAssertThrowsError(try bad.geometry(line))
    }

    func testLinkedPointsAndFixedDatum() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            var arc = try XCTUnwrap(CurveEdit(in:d,id:0x3f))
            var circle = try XCTUnwrap(CurveEdit(in:d,id:0x40))
            let base = DimensionStyle(offset:4,height:1,precision:1)
            func mark(_ target: CurveEdit,_ command: String,_ slot: Int) throws -> Edit {
                let kind = target.angles == nil ? "CIRCLE" : "ARC"
                let style = try base.applying("DIMORDINATE "+command+" @40,60 5",kind:kind)
                return Edit(dimension:.init(line:target.id,style:style,slot:slot))
            }
            var history = History(done:try [mark(arc,"Y START",0),mark(arc,"X END",1),mark(circle,"Y CENTER",0)])
            let before = try d.replay(history)
            arc.center = .init(32,62,0)
            arc.radius = 20
            arc.angles = .init(1.5 * Double.pi,0)
            circle.center = .init(76,72,0)
            history.done += [Edit(curve:arc),Edit(curve:circle)]
            _ = try await Library.shared.save(history,item:item,source:before)
            let loaded = try await Library.shared.open(item)
            XCTAssertEqual(loaded.labels.suffix(3).map(\.text),["-18.0","12.0","12.0"])
            XCTAssertEqual(loaded.dimensions[arc.id]?[1]?.datum,SIMD2(40,60))
            history.redo.append(history.done.removeLast())
            history.redo.append(history.done.removeLast())
            XCTAssertEqual(try loaded.replay(history).labels,before.labels)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }
}
