import SwiftUI
import Darwin

// One session per opening. Metal callbacks and the footprint sampler run off the main thread.
final class ViewerMetrics: @unchecked Sendable {
    static var now: Double { ProcessInfo.processInfo.systemUptime }
    private let start: Double
    private let imported: Bool
    private let lock = NSLock()
    private let timer = DispatchSource.makeTimerSource(queue:.global(qos:.utility))
    private var peak: UInt64 = 0
    private var loaded: Double?
    private var first: Double?
    private var frames = [Double]()
    private var cursor = 0
    private var resetAt: Double
    private var failures = 0
    private var lastCopy: String?

    init(imported: Bool, start: Double = ViewerMetrics.now) {
        self.imported = imported
        self.start = start
        resetAt = start
        timer.schedule(deadline:.now(),repeating:.milliseconds(250),leeway:.milliseconds(25))
        timer.setEventHandler { [weak self] in self?.sample() }
        timer.resume()
    }

    deinit { timer.cancel() }

    private func sample() {
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to:&info) { pointer in
            pointer.withMemoryRebound(to:integer_t.self,capacity:capacity) {
                task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        lock.lock()
        peak = max(peak,UInt64(info.phys_footprint))
        lock.unlock()
    }

    func ready(at time: Double = ViewerMetrics.now) {
        lock.lock()
        loaded = time - start
        lock.unlock()
        sample()
    }

    func frame(from begin: Double, to end: Double, success: Bool) {
        guard begin >= start, end >= begin, end.isFinite else { return }
        lock.lock()
        defer { lock.unlock() }
        if success && first == nil { first = end - start }
        guard begin >= resetAt else { return }
        guard success else { failures += 1; return }
        if frames.count < 240 { frames.append(end - begin) }
        else {
            frames[cursor] = end - begin
            cursor = (cursor + 1) % frames.count
        }
    }

    func resetFrames(at time: Double = ViewerMetrics.now) {
        lock.lock()
        resetAt = time
        cursor = 0
        failures = 0
        frames.removeAll(keepingCapacity:true)
        lock.unlock()
    }

    private static func duration(_ seconds: Double?) -> String {
        guard let seconds else { return "暂无数据" }
        return String(format:"%.2f ms",locale:Locale(identifier:"en_US_POSIX"),seconds * 1000)
    }

    func exported(from begin: Double, original: Bool, success: Bool, at time: Double = ViewerMetrics.now) {
        let line = (original ? "原样" : "编辑") + (success ? "成功 " : "失败 ") + Self.duration(time - begin)
        lock.lock()
        lastCopy = line
        lock.unlock()
        sample()
    }

    private static var platform: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let version = "iOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        #if targetEnvironment(simulator)
        return "模拟器 · \(ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "未知机型") · \(version)"
        #else
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of:&system.machine) { String(decoding:$0.prefix { $0 != 0 },as:UTF8.self) }
        return "真机 · \(model) · \(version)"
        #endif
    }

    func report() -> String {
        lock.lock()
        let values = frames.sorted()
        let memory = peak
        let reading = loaded, displayed = first, copy = lastCopy, errors = failures
        lock.unlock()
        func percentile(_ percent: Int) -> String {
            guard !values.isEmpty else { return Self.duration(nil) }
            return Self.duration(values[(values.count * percent - 1) / 100])
        }
        let footprint = memory == 0 ? "暂无数据" : String(format:"%.1f MiB",Double(memory)/1048576)
        return """
        \(Self.platform)
        \(imported ? "导入" : "重开")至图纸就绪  \(Self.duration(reading))
        首帧完成  \(Self.duration(displayed))
        进程内存采样峰值  \(footprint)

        主画布绘制  \(values.count) 帧
        P50  \(percentile(50))
        P95  \(percentile(95))
        最慢  \(percentile(100))
        绘制失败  \(errors) 次

        最近生成副本  \(copy ?? "尚未执行")
        """
    }
}

struct PerformanceReport: View {
    let metrics: ViewerMetrics
    @State private var snapshot = ""
    var body: some View {
        List {
            Section {
                Text(snapshot).monospacedDigit()
                    .accessibilityIdentifier("performance.values")
            } footer: {
                Text("首帧从开始打开计至主画布首次完成 Metal 绘制。最近 240 帧按绘制开始到命令缓冲完成计时，包含排队时间。内存约每 250 毫秒采样一次，可能漏掉短时峰值。生成副本不含选择保存位置的时间。")
            }
            Button("刷新数据") { snapshot = metrics.report() }
            Button("清空帧统计") {
                metrics.resetFrames()
                snapshot = metrics.report()
            }
            ShareLink(item:snapshot) { Label("分享本次数据",systemImage:"square.and.arrow.up") }
        }
        .onAppear { snapshot = metrics.report() }
        .navigationTitle("本机性能")
        .navigationBarTitleDisplayMode(.inline)
    }
}
