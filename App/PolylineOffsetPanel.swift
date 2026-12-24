import SwiftUI

struct PolylineOffsetPanel: View {
    let source: Polyline
    let commit: (Polyline) -> Void
    @State private var commandMode = false
    @State private var text = ""
    @State private var right = false
    @State private var rounded = false
    @State private var preview: Polyline?
    @State private var error: String?

    private var command: String {
        if commandMode { return text }
        guard let value = Double(text), value.isFinite, value > 0 else { return "" }
        return "OFFSET \(right ? -value : value)" + (rounded ? " ROUND" : "")
    }

    private func calculate() {
        preview = nil
        error = nil
        do {
            guard !command.isEmpty || commandMode else { throw CADFailure(reason:"请填写大于零的偏移距离。") }
            preview = try source.offset(command:command)
        } catch { self.error = error.localizedDescription }
    }

    var body: some View {
        Form {
            Section("偏移多段线") {
                Picker("方式",selection:$commandMode) {
                    Text("参数").tag(false)
                    Text("命令行").tag(true)
                }.pickerStyle(.segmented)
                if commandMode {
                    TextField("OFFSET -2 ROUND",text:$text).autocorrectionDisabled()
                        .textInputAutocapitalization(.characters).onSubmit { calculate() }
                    Text(Polyline.offsetUsage.reason).font(.footnote)
                } else {
                    TextField("偏移距离",text:$text).keyboardType(.decimalPad)
                    Picker("沿顶点顺序",selection:$right) {
                        Text("左侧").tag(false)
                        Text("右侧").tag(true)
                    }.pickerStyle(.segmented)
                    Toggle("外角圆滑连接",isOn:$rounded)
                }
                Button("计算预览",action:calculate)
                if let error { Text(error).foregroundStyle(.orange) }
            }
            if let preview, let original = try? source.geometry(), let result = try? preview.geometry() {
                Section("橙色为原路径，绿色为偏移副本") {
                    PatternPreview(group:original.edges,copies:result.edges).frame(height:220)
                    Text("\(preview.vertices.count) 个顶点 · \(preview.layer)").font(.caption)
                    Button("保留原路径并添加副本") { commit(preview) }
                }
            }
        }
        .navigationTitle("偏移副本").navigationBarTitleDisplayMode(.inline)
        .onChange(of:commandMode) { _ in text = ""; preview = nil; error = nil }
        .onChange(of:command) { _ in preview = nil; error = nil }
    }
}
