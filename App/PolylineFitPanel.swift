import SwiftUI

struct PolylineFitPanel: View {
    let source: Polyline
    let commit: (Polyline,Bool) -> Void
    @State private var kind = "FIT"
    @State private var tolerance = "0.1"
    @State private var command = "PEDIT FIT"
    @State private var manual = false
    @State private var request: UUID?
    @State private var pending = false
    @State private var result: Polyline?
    @State private var edges = [Segment]()
    @State private var original = [Segment]()
    @State private var error: String?

    private var input: String {
        if manual { return command }
        return kind == "SPLINE" ? "PEDIT SPLINE "+tolerance : "PEDIT "+kind
    }

    private func calculate() {
        pending = true
        error = nil
        result = nil
        request = UUID()
    }

    private func preview() async {
        guard let token = request else { return }
        let path = source, text = input
        do {
            let (fit,before,after) = try await Task.detached(priority:.userInitiated) {
                let fit = try path.fitting(command:text)
                return (fit,try path.geometry().edges,try fit.geometry().edges)
            }.value
            guard token == request, !Task.isCancelled else { return }
            original = before
            edges = after
            result = fit
        } catch {
            guard token == request, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        pending = false
    }

    var body: some View {
        Form {
            Section("拟合方式") {
                Toggle("命令行",isOn:$manual)
                if manual {
                    TextField("PEDIT FIT",text:$command).autocorrectionDisabled()
                        .textInputAutocapitalization(.characters).onSubmit { calculate() }
                    Text(Polyline.fitUsage.reason).font(.footnote)
                } else {
                    Picker("曲线",selection:$kind) {
                        Text("相切圆弧").tag("FIT")
                        Text("三次样条").tag("SPLINE")
                        if source.fitNodes != nil { Text("恢复节点").tag("DECURVE") }
                    }.pickerStyle(.segmented)
                    if kind == "SPLINE" {
                        TextField("最大弦偏差（图形单位）",text:$tolerance).keyboardType(.decimalPad)
                        Text("按指定误差细分为直线段。误差越小，顶点越多。").font(.footnote)
                    }
                }
                if let saved = source.fitNodes {
                    Text("重新拟合将从上次保存的 \(saved.count) 个原始节点开始。").font(.footnote)
                }
                Button("计算预览",action:calculate).disabled(pending)
                if pending { ProgressView() }
                if let error { Text(error).foregroundStyle(.orange) }
            }
            if let result {
                Section("橙色为当前路径，绿色为计算结果") {
                    PatternPreview(group:original,copies:edges).frame(height:220)
                    Text("顶点 \(source.vertices.count) → \(result.vertices.count) · \(result.closed ? "闭合" : "开放")")
                        .font(.caption.monospacedDigit())
                    if let old = PolylineMeasures(source), let new = PolylineMeasures(result) {
                        LabeledContent("中心线长度",value:String(format:"%.7g → %.7g",old.length,new.length))
                        if let a = old.area, let b = new.area {
                            LabeledContent("闭合面积",value:String(format:"%.7g → %.7g",a,b))
                        }
                    }
                    Button("应用并保存") { commit(result,false) }
                    Button("保留当前路径并添加独立副本") { commit(result,true) }
                }
            }
            Text("已有圆弧保持原样。副本不继承填充和尺寸关联。拟合结果以轻量多段线导出，原始节点仅保存在本地。修改顶点或开闭状态会清除当前拟合记录，仍可撤销。")
                .font(.footnote)
        }
        .navigationTitle("曲线拟合").navigationBarTitleDisplayMode(.inline)
        .onChange(of:input) { _ in
            request = nil
            pending = false
            error = nil
            result = nil
        }
        .task(id:request) { await preview() }
    }
}
