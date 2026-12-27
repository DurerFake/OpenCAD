import XCTest
import SwiftUI
@testable import OpenCAD

final class BigFontTests: XCTestCase {
    private func file(_ name: String,_ ext: String = "shx") throws -> URL {
        try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext))
    }

    func testBoundedBigFontAndMixedAdvance() throws {
        let data = try Data(contentsOf:file("OpenHan"))
        for n in 0..<data.count {
            XCTAssertThrowsError(try SHXBigFont(data:Data(data.prefix(n)),page:39))
        }
        for i in [25,29,34,47,55,63] {
            var bad = data
            bad[i] = 0xff
            XCTAssertThrowsError(try SHXBigFont(data:bad,page:39))
        }
        var duplicate = data
        duplicate[59] = data[51]
        duplicate[60] = data[52]
        XCTAssertThrowsError(try SHXBigFont(data:duplicate,page:39))
        let big = try SHXBigFont(data:data,page:39)
        let main = try SHXFont(data:Data(contentsOf:file("OpenStroke")))
        let font = try XCTUnwrap(SHXFont(main:main,big:big))
        let run = try XCTUnwrap(font.run("工程图 CAD 01"))
        XCTAssertEqual(run.width,90.75,accuracy:1e-8)
        XCTAssertEqual(run.above,10)
        XCTAssertEqual(try XCTUnwrap(font.run("中")).path.boundingBox.height,10,accuracy:1e-8)
        XCTAssertNil(font.run("未收录"))
        let tw = try SHXBigFont(data:Data(contentsOf:file("OpenHanTW")),page:41)
        let traditional = try XCTUnwrap(SHXFont(main:nil,big:tw))
        XCTAssertEqual(traditional.run("中心")?.width,36)
        XCTAssertNil(traditional.run("中A"))
        XCTAssertNil(traditional.run("图"))
        XCTAssertThrowsError(try SHXBigFont(data:data,page:0))
        XCTAssertThrowsError(try SHXFont(data:data))
    }

    func testLocalPairAndExport() async throws {
        for ext in ["dxf","dwg"] {
            let url = try file("MixedHan",ext)
            let (item,d) = try await Library.shared.importFile(url)
            let style = try XCTUnwrap(d.fontReport.first?.style)
            XCTAssertEqual(style.big,"OpenHan.shx")
            XCTAssertEqual(d.labels.first?.text,"工程图 CAD 01")
            let large = try file("OpenHan")
            let only = try await Library.shared.setFont(item,style:style.id,url:large,bigPage:39)
            XCTAssertEqual(only.fontReport.first?.drawn,1)
            let paired = try await Library.shared.setFont(item,style:style.id,url:file("OpenStroke"))
            XCTAssertEqual(paired.fontReport.first?.drawn,5)
            XCTAssertEqual(paired.fontReport.first?.strokeRows,2)
            XCTAssertEqual(paired.fontReport.first?.example,"未收录")
            XCTAssertNotNil(paired.labels.first?.font?.strokes)
            do {
                _ = try await Library.shared.setFont(item,style:style.id,url:large,bigPage:41)
                XCTFail("Unrelated encoding replaced the valid pair")
            } catch is CADFailure {}
            let restored = try await Library.shared.open(item)
            XCTAssertEqual(restored.strokeFonts[style.id]?.big?.page,39)
            XCTAssertEqual(restored.fontReport.first?.drawn,5)
            let original = try await Library.shared.export(item,scene:restored,target:ext)
            XCTAssertEqual(original.bytes,try Data(contentsOf:url))
            let label = try XCTUnwrap(restored.labels.first { $0.text == "未收录" })
            let update = TextChange(id:try XCTUnwrap(label.textID),before:label.text,value:"中心")
            let edited = try await Library.shared.save(History(done:[Edit(textChanges:[update])]),item:item,source:restored)
            XCTAssertEqual(edited.fontReport.first?.drawn,6)
            let result = try await Library.shared.export(item,scene:edited,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try result.bytes.write(to:temp)
            let reread = try Drawing.load(temp)
            XCTAssertEqual(reread.fontReport.first?.style,style)
            XCTAssertEqual(reread.fontReport.first?.drawn,0)
            XCTAssertEqual(reread.labels,edited.labels)
            if ext == "dxf" { try storeHatchProbe(result.bytes,"mixed-han") }
            let mainOnly = try await Library.shared.setFont(item,style:style.id,url:nil,bigPage:39)
            XCTAssertEqual(mainOnly.fontReport.first?.drawn,1)
            XCTAssertNil(mainOnly.strokeFonts[style.id]?.big)
            let back = try await Library.shared.setFont(item,style:style.id,url:large,bigPage:39)
            XCTAssertEqual(back.fontReport.first?.drawn,6)
            let bigOnly = try await Library.shared.setFont(item,style:style.id,url:nil)
            XCTAssertEqual(bigOnly.fontReport.first?.drawn,2)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }
}
