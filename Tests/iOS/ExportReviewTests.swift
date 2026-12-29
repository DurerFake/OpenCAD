import XCTest
@testable import OpenCAD

final class ExportReviewTests: XCTestCase {
    func testOriginalRecoveryDoesNotResetWorkingDrawing() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let source = try Data(contentsOf:url)
            let (item,base) = try await Library.shared.importFile(url)
            let clean = try await Library.shared.export(item,scene:base,target:ext)
            XCTAssertTrue(clean.isOriginal)
            XCTAssertEqual(clean.bytes,source)
            let line = Edit(create:try Primitive("LINE 110,10 120,20",layer:"Walls"))
            _ = try await Library.shared.save(History(done:[line]),item:item,source:base)
            let edited = try await Library.shared.open(item)
            do {
                _ = try await Library.shared.export(item,scene:edited,target:ext == "dwg" ? "dxf" : "dwg")
                XCTFail("Cross-format export must not fall back to original bytes")
            } catch { XCTAssertTrue(error.localizedDescription.contains("跨格式")) }
            let recovered = try await Library.shared.originalCopy(item)
            XCTAssertTrue(recovered.isOriginal)
            XCTAssertEqual(recovered.bytes,source)
            let reopened = try await Library.shared.open(item)
            XCTAssertEqual(reopened.history.done.count,1)
            let copy = try await Library.shared.export(item,scene:reopened,target:item.copyExtension)
            XCTAssertFalse(copy.isOriginal)
            XCTAssertNotEqual(copy.bytes,source)
            XCTAssertEqual(try Data(contentsOf:item.url),source)
        }
    }

    func testBlockWeightCorruptionWithUnchangedDisplayList() throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Bends",withExtension:ext))
            let scene = try Drawing.load(url)
            let check = try Drawing.load(url)
            let line = try XCTUnwrap(check.lines.first)
            let node = try XCTUnwrap(line.block)
            let changes = DXFDefinitions()
            try DXFInsert.verifySplines(scene,check,changes:changes)
            check.blocks[node].splines[line.id]?.weights = [1,3,1]
            XCTAssertThrowsError(try DXFInsert.verifySplines(scene,check,changes:changes))
            check.blocks[node].splines.removeAll()
            XCTAssertThrowsError(try DXFInsert.verifySplines(scene,check,changes:changes))
        }
    }
}
