import XCTest
import SwiftUI
@testable import OpenCAD

final class StrokeTests: XCTestCase {
    private func sample(_ name: String,_ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext))
    }

    func testProjectFonts() async throws {
        let file = try sample("OpenStroke","shx")
        for ext in ["dwg","dxf"] {
            let url = try sample("Stroke",ext)
            let (item,original) = try await Library.shared.importFile(url)
            let row = try XCTUnwrap(original.fontReport.first)
            XCTAssertEqual(row.style.name,"OpenStroke")
            XCTAssertEqual(row.style.file,"OpenStroke.shx")
            XCTAssertEqual(row.style.big,"gbcbig.shx")
            XCTAssertEqual(row.drawn,0)
            let d = try await Library.shared.setFont(item,style:row.id,url:file)
            XCTAssertEqual(d.fontReport.first?.drawn,2)
            XCTAssertEqual(d.fontReport.first?.example,"FLOW")
            let stroke = try XCTUnwrap(SingleLine(d.labels[0]))
            XCTAssertNotNil(stroke.strokes)
            XCTAssertEqual(stroke.along.x,62.4,accuracy:1e-7)
            XCTAssertNotNil(SingleLine(d.labels[2])?.line)
            let (other,_) = try await Library.shared.importFile(url)
            let untouched = try await Library.shared.open(other)
            XCTAssertEqual(untouched.fontReport.first?.drawn,0)
            do {
                _ = try await Library.shared.setFont(item,style:row.id,url:url)
                XCTFail("Invalid replacement accepted")
            } catch is CADFailure {}
            let copy = try await Library.shared.export(item,scene:d,target:ext)
            XCTAssertEqual(copy.bytes,try Data(contentsOf:url))
            let id = try XCTUnwrap(d.labels[2].textID)
            let change = TextChange(id:id,before:"FLOW",value:"CAD")
            let state = History(done:[Edit(textChanges:[change])])
            let edited = try await Library.shared.save(state,item:item,source:d)
            XCTAssertEqual(edited.fontReport.first?.drawn,3)
            let reopened = try await Library.shared.open(item)
            XCTAssertEqual(reopened.fontReport.first?.drawn,3)
            XCTAssertEqual(try reopened.replay(History()).fontReport.first?.drawn,2)
            let result = try await Library.shared.export(item,scene:reopened,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try result.bytes.write(to:temp)
            let checked = try Drawing.load(temp)
            XCTAssertEqual(checked.labels,reopened.labels)
            XCTAssertEqual(checked.fontReport.first?.style,row.style)
            XCTAssertEqual(checked.fontReport.first?.drawn,0)
            let removed = try await Library.shared.setFont(item,style:row.id,url:nil)
            XCTAssertEqual(removed.fontReport.first?.drawn,0)
            XCTAssertEqual(removed.labels[2].text,"CAD")
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testUnicodeAndLimits() throws {
        func font(_ code: [UInt8]) throws -> SHXFont {
            var bytes = Data("AutoCAD-86 unifont 1.0\r\n".utf8)
            bytes.append(contentsOf:[26,2,0,0,0,7,0,0,10,2,0,0,0,0])
            bytes.append(contentsOf:[0x4c,0x75,UInt8(code.count+1),0,0])
            bytes.append(contentsOf:code)
            return try SHXFont(data:bytes)
        }
        let glyph = try font([5,0xa4,0xa0,0xac,0xa8,6,14,0x54,2,0xc0,0])
        XCTAssertEqual(glyph.run("界界")?.width,24)
        XCTAssertNil(glyph.run("界A"))
        XCTAssertNil(try font([7,0x4c,0x75,0]).run("界"))
        XCTAssertNil(try font([6,0]).run("界"))
        XCTAssertNil(try font([3,0,0]).run("界"))
        XCTAssertNil(try font([8,1,0]).run("界"))
        let data = try Data(contentsOf:sample("OpenStroke","shx"))
        for n in 0..<data.count { XCTAssertThrowsError(try SHXFont(data:Data(data.prefix(n)))) }
        let parsed = try SHXFont(data:data)
        XCTAssertEqual(parsed.run("CAD 01")?.width,52)
        XCTAssertEqual(parsed.run("A-01")?.width,35)
        XCTAssertNil(parsed.run("界"))
        XCTAssertNil(parsed.run(String(repeating:"A",count:4097)))
        XCTAssertThrowsError(try SHXFont(data:Data("AutoCAD-86 bigfont 1.0\r\n".utf8)))
    }

    @MainActor
    func testStrokeInk() throws {
        let d = try Drawing.load(sample("Stroke","dwg"))
        let id = try XCTUnwrap(d.fontReport.first?.id)
        d.applyFonts([id:try SHXFont(data:Data(contentsOf:sample("OpenStroke","shx")))])
        d.labels = [d.labels[0]]
        let size = CGSize(width:360,height:180)
        let camera = Camera.focused(d.labels[0],in:d,size:size)
        let view = TextOverlay(drawing:d,camera:camera,hidden:[],query:"").frame(width:360,height:180)
        let image = try XCTUnwrap(ImageRenderer(content:view).cgImage)
        var pixels = [UInt8](repeating:0,count:360*180*4)
        try pixels.withUnsafeMutableBytes { bytes in
            let cg = try XCTUnwrap(CGContext(data:bytes.baseAddress,width:360,height:180,bitsPerComponent:8,
                                            bytesPerRow:1440,space:CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            cg.draw(image,in:CGRect(origin:.zero,size:size))
        }
        let ink = (0..<(360*180)).filter { pixels[$0*4+3] > 32 }
        XCTAssertGreaterThan(ink.count,100)
        XCTAssertTrue(ink.allSatisfy { (1..<359).contains($0%360) && (1..<179).contains($0/360) })
    }
}
