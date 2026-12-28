import XCTest
import UIKit

final class ViewerJourneyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["OPENCAD_UI_LIBRARY"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication,_ id: String) -> XCUIElement {
        let match = app.descendants(matching:.any).matching(identifier:id).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout:30),"Missing \(id)")
        return match
    }

    @MainActor
    private func wait(_ element: XCUIElement,_ condition: String) {
        let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:condition),object:element)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:20),.completed,"\(element) failed \(condition)")
    }

    @MainActor
    private func tap(_ app: XCUIApplication,_ id: String) {
        let control = element(app,id)
        wait(control,"enabled == true AND hittable == true")
        control.tap()
    }

    @MainActor
    private func image(_ canvas: XCUIElement,_ name: String) throws -> [UInt8] {
        XCTAssertGreaterThan(canvas.frame.width,240)
        XCTAssertGreaterThan(canvas.frame.height,180)
        let shot = canvas.screenshot()
        let attachment = XCTAttachment(screenshot:shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let cg = try XCTUnwrap(shot.image.cgImage)
        let width = 200, height = 240
        var pixels = [UInt8](repeating:0,count:width*height)
        try pixels.withUnsafeMutableBytes { bytes in
            let ctx = try XCTUnwrap(CGContext(data:bytes.baseAddress,width:width,height:height,
                bitsPerComponent:8,bytesPerRow:width,space:CGColorSpaceCreateDeviceGray(),
                bitmapInfo:CGImageAlphaInfo.none.rawValue))
            ctx.interpolationQuality = .high
            ctx.draw(cg,in:CGRect(x:0,y:0,width:width,height:height))
        }
        return pixels
    }

    @MainActor
    func testDWGZoomAndReport() throws {
        let app = launch()
        tap(app,"sample.Studio.dwg")
        let canvas = element(app,"viewer.canvas")
        wait(canvas,"hittable == true")
        tap(app,"viewer.fit")
        let before = try image(canvas,"Studio full view")
        let scale = try XCTUnwrap(canvas.value as? String)
        canvas.pinch(withScale:1.8,velocity:1.2)
        XCTAssertNotEqual(canvas.value as? String,scale)
        let zoomed = try image(canvas,"Studio enlarged")
        let changed = zip(before,zoomed).filter { abs(Int($0.0)-Int($0.1)) > 10 }.count
        XCTAssertGreaterThan(changed,250,"The drawing must visibly respond to zoom")
        tap(app,"viewer.fit")
        XCTAssertEqual(canvas.value as? String,scale)
        tap(app,"viewer.report")
        tap(app,"report.done")
        tap(app,"viewer.close")
        _ = element(app,"project.Studio.dwg")
    }

    @MainActor
    func testDXFTouchDrawReopenAndUndo() throws {
        let app = launch()
        tap(app,"sample.Plan.dxf")
        let canvas = element(app,"viewer.canvas")
        tap(app,"viewer.fit")
        let original = try XCTUnwrap(canvas.value as? String)
        XCTAssertFalse(element(app,"viewer.undo").isEnabled)
        tap(app,"viewer.draw")
        tap(app,"draw.touch")
        let draft = element(app,"draft.canvas")
        XCTAssertGreaterThan(draft.frame.height,160)
        draft.coordinate(withNormalizedOffset:CGVector(dx:0.25,dy:0.35)).tap()
        XCTAssertEqual(element(app,"draft.prompt").label,"终点")
        XCTAssertFalse(app.buttons["draft.done"].exists)
        draft.coordinate(withNormalizedOffset:CGVector(dx:0.75,dy:0.65)).tap()
        XCTAssertEqual(element(app,"draft.prompt").label,"确认预览或撤回上一个点")
        tap(app,"draft.done")
        wait(element(app,"viewer.undo"),"enabled == true AND hittable == true")
        let edited = try XCTUnwrap(canvas.value as? String)
        XCTAssertNotEqual(edited,original)
        let drawn = try image(canvas,"Plan edited")
        app.terminate()
        app.launch()
        tap(app,"project.Plan.dxf")
        tap(app,"viewer.fit")
        XCTAssertEqual(canvas.value as? String,edited)
        tap(app,"viewer.undo")
        wait(element(app,"viewer.redo"),"enabled == true")
        XCTAssertEqual(canvas.value as? String,original)
        let undone = try image(canvas,"Plan undo")
        XCTAssertGreaterThan(zip(drawn,undone).filter { abs(Int($0.0)-Int($0.1)) > 5 }.count,20)
        tap(app,"viewer.redo")
        wait(element(app,"viewer.undo"),"enabled == true")
        XCTAssertEqual(canvas.value as? String,edited)
    }
}
