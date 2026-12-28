import SwiftUI

struct PolyCornerPanel: View {
    let source: Polyline
    let commit: (Polyline) -> Void
    @State var index: Int
    @State private var manual = false
    @State private var all = false
    @State private var bevel = false
    @State private var first = ""
    @State private var second = ""
    @State private var text = ""
    @State private var preview: Polyline?
    @State private var audit: PathAudit?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var command: String {
        if manual { return text }
        let target = all ? "ALL" : String(index+1)
        return (bevel ? "CHAMFER \(first) \(second) " : "FILLET \(first) ")+target
    }

    private func calculate() {
        preview = nil
        error = nil
        audit = nil
        do {
            let result = try PolyCorner(command).candidate(source)
            audit = PathAudit(result)
            preview = result
        }
        catch { self.error = error.localizedDescription }
    }

    var body: some View {
        Form {
            Section {
                Picker("方式",selection:$manual) {
                    Text("参数").tag(false)
                    Text("命令行").tag(true)
                }.pickerStyle(.segmented)
                PolyCanvas(shape:source,index:$index)
                if manual {
                    TextField("FILLET 5 ALL",text:$text).autocorrectionDisabled()
                        .textInputAutocapitalization(.characters).onSubmit { calculate() }
                    Text("当前顶点 \(index+1) · \(PolyCorner.usage.reason)").font(.caption)
                } else {
                    Toggle("全部转角",isOn:$all)
                    if !all {
                        Stepper("顶点 \(index+1) / \(source.vertices.count)",value:$index,in:0...(source.vertices.count-1))
                    }
                    Picker("类型",selection:$bevel) {
                        Text("圆角").tag(false)
                        Text("倒角").tag(true)
                    }.pickerStyle(.segmented)
                    TextField(bevel ? "沿前一段回退距离" : "圆角半径",text:$first).keyboardType(.decimalPad)
                    if bevel { TextField("沿后一段前进距离",text:$second).keyboardType(.decimalPad) }
                }
                Text("倒角沿中心线量距。全部处理会跳过相切或共线顶点。预览会检查中心线并标红冲突段。").font(.caption)
                Button("计算预览",action:calculate)
                if let error { Text(error).foregroundStyle(.orange) }
            }
            if let preview, let audit {
                Section("结果 · \(preview.vertices.count) 个顶点") {
                    PolyCanvas(shape:preview,index:.constant(-1),audit:audit)
                    Text(audit.message).font(.caption)
                    if audit != .simple { Text("无法应用，请调整参数或修复原轮廓。").foregroundStyle(.orange) }
                    if let metrics = PolylineMeasures(preview) {
                        Text(String(format:"中心线长度 %.8g",metrics.length))
                    }
                    Button("应用并返回多段线编辑") {
                        guard audit == .simple else { return }
                        commit(preview)
                        dismiss()
                    }.disabled(audit != .simple)
                }
            }
        }
        .navigationTitle("圆角与倒角").navigationBarTitleDisplayMode(.inline)
        .onChange(of:command) { _ in preview = nil; error = nil }
    }
}
