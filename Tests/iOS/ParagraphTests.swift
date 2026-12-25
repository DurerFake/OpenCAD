import XCTest
import SwiftUI
import CoreText
@testable import OpenCAD

final class ParagraphTests: XCTestCase {
    private func sample(_ name: String,_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext))
    }

    func testAnchorsWrappingAndExport() async throws {
        let file = try sample("OpenStroke","shx")
        for ext in ["dwg","dxf"] {
            let url = try sample("Paragraph",ext)
            let (item,d) = try await Library.shared.importFile(url)
            let style = try XCTUnwrap(d.fontReport.first?.id)
            let scene = try await Library.shared.setFont(item,style:style,url:file)
            let report = try XCTUnwrap(scene.fontReport.first)
            XCTAssertEqual(report.drawn,2)
            XCTAssertEqual(report.mixed,1)
            XCTAssertEqual(report.formatted,1)
            XCTAssertEqual(report.example,"FLOW")
            XCTAssertEqual(report.strokeRows,4)
            XCTAssertEqual(scene.labels.count,3)
            let first = scene.labels[0]
            let box = try XCTUnwrap(first.mtext?.layout)
            XCTAssertEqual(box.rows.map(\.text),["CAD","01","A-01"])
            XCTAssertEqual(box.rows.map(\.baseline),[1,3.5,6])
            XCTAssertEqual(box.height,6.2,accuracy:1e-8)
            let bounds = try XCTUnwrap(SingleLine(first))
            XCTAssertEqual(bounds.along.x,22,accuracy:1e-8)
            XCTAssertEqual(bounds.bottom.y+bounds.up.y,first.position.y,accuracy:1e-8)
            let middle = try XCTUnwrap(SingleLine(scene.labels[1]))
            XCTAssertEqual(middle.center.x,scene.labels[1].position.x,accuracy:1e-8)
            XCTAssertEqual(middle.center.y,scene.labels[1].position.y,accuracy:1e-8)
            XCTAssertEqual(middle.paragraph?.rows.map(\.text),["CAD","","FLOW"])
            XCTAssertEqual(middle.paragraph?.fallbackCount,1)
            XCTAssertGreaterThan(abs(middle.along.y),1)
            let rich = scene.labels[2]
            XCTAssertEqual(rich.displayText,"CAD\n01")
            XCTAssertFalse(rich.accepts(rich.text))
            XCTAssertTrue(rich.matches("CAD\n01"))
            let end = try XCTUnwrap(SingleLine(rich))
            XCTAssertEqual(end.bottom.x+end.along.x,rich.position.x,accuracy:1e-8)
            XCTAssertEqual(end.bottom.y+end.along.y,rich.position.y,accuracy:1e-8)
            let change = TextChange(id:try XCTUnwrap(first.textID),before:first.text,value:"CAD\nCAD")
            let state = History(done:[Edit(textChanges:[change])])
            _ = try await Library.shared.save(state,item:item,source:scene)
            let edited = try await Library.shared.open(item)
            XCTAssertEqual(edited.labels.first?.mtext?.layout?.rows.count,2)
            XCTAssertEqual(try edited.replay(History()).labels.first?.mtext?.layout?.rows.count,3)
            let copy = try await Library.shared.export(item,scene:edited,target:ext)
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"paragraph") }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let checked = try Drawing.load(temp)
            XCTAssertEqual(checked.labels,edited.labels)
            XCTAssertEqual(checked.labels.last?.text,rich.text)
            XCTAssertEqual(checked.labels.first?.mtext?.spacing,1.5)
            XCTAssertEqual(checked.labels.first?.mtext?.style,2)
            XCTAssertEqual(try Data(contentsOf:url),try Data(contentsOf:item.url))
        }
    }

    func testScopedFormattingAndLimits() throws {
        XCTAssertEqual(MText.paragraphs(#"a\\Pipe\Pb"#),"a\\\\Pipe\nb")
        let runs = MTextRuns(#"{\C1;\H2x;A{\L中\l}}B\~\S1#2; %%d"#,height:4).value
        XCTAssertEqual(runs.string,"A中B\u{00a0}1/2 °")
        let font = NSAttributedString.Key(kCTFontAttributeName as String)
        let red = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
        let underline = NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)
        XCTAssertNotNil(runs.attribute(red,at:0,effectiveRange:nil))
        XCTAssertNotNil(runs.attribute(underline,at:1,effectiveRange:nil))
        XCTAssertNil(runs.attribute(underline,at:2,effectiveRange:nil))
        XCTAssertNil(runs.attribute(red,at:2,effectiveRange:nil))
        let a = runs.attribute(font,at:0,effectiveRange:nil) as! CTFont
        let b = runs.attribute(font,at:2,effectiveRange:nil) as! CTFont
        XCTAssertEqual(CTFontGetSize(a),2*CTFontGetSize(b))
        for invalid in [#"{\C3;lost"#,#"\Hnan;bad"#,#"\C51"#,String(repeating:"{",count:17)+"a"] {
            XCTAssertEqual(MTextRuns(invalid,height:4).value.string,invalid)
        }
        let d = try Drawing.load(sample("Paragraph","dxf"))
        var first = try XCTUnwrap(d.labels.first)
        first.text = String(repeating:"中\n",count:513)
        XCTAssertNil(MTextLayout(first,font:nil))
        first.text = "文字😀说明"
        first.mtextWidth = 0.01
        let layout = try XCTUnwrap(MTextLayout(first,font:nil))
        XCTAssertEqual(layout.rows.map(\.text).joined(),first.text)
    }

    @MainActor
    func testParagraphInkAndFocus() throws {
        let d = try Drawing.load(sample("Paragraph","dwg"))
        let id = try XCTUnwrap(d.fontReport.first?.id)
        d.applyFonts([id:try SHXFont(data:Data(contentsOf:sample("OpenStroke","shx")))])
        let size = CGSize(width:360,height:240)
        let labels = d.labels
        for label in labels {
            d.labels = [label]
            let camera = Camera.focused(label,in:d,size:size)
            let frame = try XCTUnwrap(SingleLine(label))
            let center = camera.screen(frame.center,in:d,size:size)
            XCTAssertEqual(center.x,180,accuracy:1e-6)
            XCTAssertEqual(center.y,120,accuracy:1e-6)
            let view = TextOverlay(drawing:d,camera:camera,hidden:[],query:"").frame(width:360,height:240)
            let image = try XCTUnwrap(ImageRenderer(content:view).cgImage)
            var pixels = [UInt8](repeating:0,count:360*240*4)
            try pixels.withUnsafeMutableBytes { bytes in
                let cg = try XCTUnwrap(CGContext(data:bytes.baseAddress,width:360,height:240,bitsPerComponent:8,
                    bytesPerRow:1440,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
                cg.draw(image,in:CGRect(origin:.zero,size:size))
            }
            let ink = (0..<(360*240)).filter { pixels[$0*4+3] > 32 }
            XCTAssertGreaterThan(ink.count,50)
            XCTAssertTrue(ink.allSatisfy { (1..<359).contains($0%360) && (1..<239).contains($0/360) })
            if label.attachment == 9 {
                XCTAssertTrue(ink.contains { pixels[$0*4] > 64 && pixels[$0*4+1] < 32 })
            }
        }
    }
}
