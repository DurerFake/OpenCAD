import XCTest
import SwiftUI
@testable import OpenCAD

final class VerticalTests: XCTestCase {
    private func file(_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Vertical",withExtension:ext))
    }

    func testColumnsAndExport() async throws {
        for ext in ["dxf","dwg"] {
            let url = try file(ext)
            let (item,d) = try await Library.shared.importFile(url)
            let first = try XCTUnwrap(d.labels.first)
            let id = try XCTUnwrap(first.font?.id)
            let big = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"OpenHan",withExtension:"shx"))
            let loaded = try await Library.shared.setFont(item,style:id,url:big,bigPage:39)
            let report = try XCTUnwrap(loaded.fontReport.first { $0.id == id })
            XCTAssertEqual(report.vertical,2)
            XCTAssertEqual(report.strokeRows,5)
            let line = try XCTUnwrap(SingleLine(loaded.labels[0]))
            let column = try XCTUnwrap(line.paragraph)
            XCTAssertEqual(column.rows.map(\.text),["工","程","图"])
            XCTAssertEqual(line.bottom.y+line.up.y,first.position.y+first.height,accuracy:1e-6)
            XCTAssertGreaterThan(line.up.y,3*first.height)
            let center = try XCTUnwrap(SingleLine(loaded.labels[1]))
            XCTAssertGreaterThan(abs(center.up.x),1)
            XCTAssertEqual(center.center.x,loaded.labels[1].position.x,accuracy:1e-6)
            XCTAssertEqual(center.center.y,loaded.labels[1].position.y,accuracy:1e-6)
            let rowID = try XCTUnwrap(loaded.labels[2].font?.id)
            let both = try await Library.shared.setFont(item,style:rowID,url:big,bigPage:39)
            let m = both.labels[2]
            XCTAssertTrue(m.matches("工程A"))
            let layout = try XCTUnwrap(m.mtext?.layout)
            XCTAssertEqual(layout.rows.map(\.text),["工","程","A","中","心"])
            XCTAssertEqual(layout.strokeCount,4)
            XCTAssertEqual(layout.example,"A")
            XCTAssertEqual(layout.rows[0].baseline,layout.rows[3].baseline)
            XCTAssertGreaterThan(layout.rows[1].baseline,layout.rows[0].baseline)
            XCTAssertLessThan(layout.rows[3].left,layout.rows[0].left)
            let box = try XCTUnwrap(SingleLine(m))
            XCTAssertEqual(box.bottom.x+box.along.x,m.position.x,accuracy:1e-6)
            XCTAssertNil(SingleLine(both.labels[3])?.paragraph)
            let change = TextChange(id:try XCTUnwrap(first.textID),before:first.text,value:"工程中心")
            let edited = try await Library.shared.save(History(done:[Edit(textChanges:[change])]),item:item,source:both)
            XCTAssertEqual(edited.labels.first?.font?.columns?.strokeCount,4)
            let copy = try await Library.shared.export(item,scene:edited,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let reopened = try Drawing.load(temp)
            XCTAssertEqual(reopened.labels,edited.labels)
            XCTAssertEqual(reopened.labels.first?.font?.columns?.fallbackCount,4)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"vertical") }
        }
    }

    @MainActor
    func testFocusedInk() throws {
        let d = try Drawing.load(file("dxf"))
        let label = try XCTUnwrap(d.labels.first)
        d.labels = [label]
        let size = CGSize(width:180,height:360)
        let camera = Camera.focused(label,in:d,size:size)
        let view = TextOverlay(drawing:d,camera:camera,hidden:[],query:"工程").frame(width:180,height:360)
        let image = try XCTUnwrap(ImageRenderer(content:view).cgImage)
        var pixels = [UInt8](repeating:0,count:180*360*4)
        try pixels.withUnsafeMutableBytes { bytes in
            let cg = try XCTUnwrap(CGContext(data:bytes.baseAddress,width:180,height:360,bitsPerComponent:8,
                                            bytesPerRow:720,space:CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            cg.draw(image,in:CGRect(origin:.zero,size:size))
        }
        let ink = (0..<(180*360)).filter { pixels[$0*4+3] > 32 }
        let xs = ink.map { $0%180 }, ys = ink.map { $0/180 }
        let width = try XCTUnwrap(xs.max()) - XCTUnwrap(xs.min())
        let height = try XCTUnwrap(ys.max()) - XCTUnwrap(ys.min())
        XCTAssertGreaterThan(height,2*width)
        XCTAssertGreaterThan(ink.count,100)
        XCTAssertTrue(ink.allSatisfy { (1..<179).contains($0%180) && (1..<359).contains($0/180) })
    }
}
