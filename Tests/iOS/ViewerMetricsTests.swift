import XCTest
@testable import OpenCAD

final class ViewerMetricsTests: XCTestCase {
    func testRollingWindowAndLateCompletions() {
        let session = ViewerMetrics(imported:false,start:0)
        session.ready(at:0.1)
        session.frame(from:0.1,to:0.2,success:true)
        session.resetFrames(at:1)
        session.frame(from:0.9,to:2,success:true)
        session.frame(from:2,to:.infinity,success:true)
        session.frame(from:3,to:2,success:true)
        session.frame(from:2,to:3,success:false)
        XCTAssertTrue(session.report().contains("主画布绘制  0 帧"))
        session.frame(from:3,to:4,success:true)
        for i in 1...240 {
            session.frame(from:Double(i+4),to:Double(i+4)+Double(i)/1000,success:true)
        }
        let report = session.report()
        for expected in ["重开至图纸就绪  100.00 ms","首帧完成  200.00 ms","主画布绘制  240 帧",
                         "P50  120.00 ms","P95  228.00 ms","最慢  240.00 ms","绘制失败  1 次"] {
            XCTAssertTrue(report.contains(expected),report)
        }
    }

    func testCopyOutcomeIsSessionLocal() {
        let session = ViewerMetrics(imported:true,start:10)
        session.exported(from:11,original:true,success:true,at:11.5)
        XCTAssertTrue(session.report().contains("原样成功 500.00 ms"))
        session.exported(from:12,original:false,success:false,at:12.25)
        XCTAssertTrue(session.report().contains("编辑失败 250.00 ms"))
        XCTAssertFalse(session.report().contains("原样成功"))
        XCTAssertTrue(ViewerMetrics(imported:false).report().contains("尚未执行"))
    }
}
