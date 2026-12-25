import XCTest
import SwiftUI
import simd
@testable import OpenCAD

final class AlignmentTests: XCTestCase {
    func testTextAnchorsAndEdits() async throws {
        let size = CGSize(width:390,height:650)
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Alignment",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            XCTAssertEqual(d.labels.map(\.attachment),[5,3,7,7,5,7])
            let lines = try d.labels.map { try XCTUnwrap(SingleLine($0)) }
            XCTAssertEqual(lines[0].center.x,60,accuracy:1e-8)
            XCTAssertEqual(lines[0].center.y,105,accuracy:1e-8)
            XCTAssertGreaterThan(lines[0].up.x,0)
            let topRight = lines[1].bottom + lines[1].along + lines[1].up
            XCTAssertEqual(topRight.x,60,accuracy:1e-8)
            XCTAssertEqual(topRight.y,87,accuracy:1e-8)
            XCTAssertLessThan(lines[4].along.x,0)
            XCTAssertEqual(lines[5].origin,d.labels[5].position)
            let fitted = Camera().fitted(d,hidden:[],size:size)
            for (line,label) in zip(lines,d.labels) {
                for p in line.corners {
                    XCTAssertTrue(CGRect(origin:.zero,size:size).contains(fitted.screen(p,in:d,size:size)))
                }
                let camera = Camera.focused(label,in:d,size:size)
                let center = camera.screen(line.center,in:d,size:size)
                XCTAssertEqual(center.x,195,accuracy:1e-6)
                XCTAssertEqual(center.y,325,accuracy:1e-6)
            }
            let changes = try [2,3].map { i in
                TextChange(id:try XCTUnwrap(d.labels[i].textID),before:d.labels[i].text,value:"A MUCH LONGER TITLE")
            }
            let edited = try d.replay(History(done:[Edit(textChanges:changes)]))
            for i in [2,3] {
                let line = try XCTUnwrap(SingleLine(edited.labels[i]))
                XCTAssertEqual(line.along.x,60,accuracy:1e-8)
                XCTAssertEqual(line.along.y,8,accuracy:1e-8)
                if i == 2 { XCTAssertLessThan(simd_length(line.up),simd_length(lines[i].up)) }
                else { XCTAssertEqual(line.up,lines[i].up) }
            }
            let output = try await Library.shared.export(item,scene:edited,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try output.bytes.write(to:temp)
            XCTAssertEqual(try Drawing.load(temp).labels,edited.labels)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    @MainActor
    func testTextOverlayInk() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Alignment",withExtension:"dwg"))
        let d = try Drawing.load(url)
        let size = CGSize(width:360,height:180)
        let labels = d.labels
        for label in labels {
            d.labels = [label]
            let camera = Camera.focused(label,in:d,size:size)
            let view = TextOverlay(drawing:d,camera:camera,hidden:[],query:"").frame(width:360,height:180)
            let image = try XCTUnwrap(ImageRenderer(content:view).cgImage)
            var pixels = [UInt8](repeating:0,count:360*180*4)
            try pixels.withUnsafeMutableBytes { bytes in
                let cg = try XCTUnwrap(CGContext(data:bytes.baseAddress,width:360,height:180,bitsPerComponent:8,
                                                 bytesPerRow:1440,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
                cg.draw(image,in:CGRect(origin:.zero,size:size))
            }
            let ink = (0..<(360*180)).filter { pixels[$0*4+3] > 32 }
            XCTAssertGreaterThan(ink.count,20,label.text)
            XCTAssertTrue(ink.allSatisfy { (1..<359).contains($0%360) && (1..<179).contains($0/360) },label.text)
        }
    }
}
