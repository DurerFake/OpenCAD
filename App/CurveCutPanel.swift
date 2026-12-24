import SwiftUI

struct CurveCutPanel: View {
    let first,second: Segment
    let drawing: Drawing
    let commit: (Edit) -> Void
    @State private var tool = PairTool.trim
    @State private var choice = 0
    @Environment(\.dismiss) private var close

    var body: some View {
        NavigationStack {
            Form {
                if first.kind != "CIRCLE" {
                    Picker("操作",selection:$tool) {
                        Text("修剪").tag(PairTool.trim)
                        Text("延伸").tag(PairTool.extendLine)
                    }.pickerStyle(.segmented).onChange(of:tool) { _ in choice = 0 }
                }
                if let list = try? CurveCut.options(first,second,in:drawing,tool:tool),
                   list.indices.contains(choice) {
                    let option = list[choice]
                    Section("选择结果") {
                        Picker("处理方式",selection:$choice) {
                            ForEach(list.indices,id:\.self) { i in Text(list[i].title).tag(i) }
                        }.pickerStyle(.inline)
                    }
                    Section("橙色为原图和边界，绿色为保留部分") {
                        PatternPreview(group:drawing.lines.filter { $0.id == first.id || $0.id == second.id },
                                       copies:option.pieces.flatMap { $0.edges(first,id:first.id) }).frame(height:200)
                        Button("确认\(tool.title)") {
                            let cut = CurveCut(first:first.id,second:second.id,tool:tool,choice:choice,
                                               extra:option.pieces.count == 2 ? Polyline.newID : nil)
                            close()
                            commit(Edit(cut:cut))
                        }
                    }
                } else { Text(CurveCut.invalid.reason).foregroundStyle(.secondary) }
            }.navigationTitle("曲线修剪与延伸").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("取消") { close() } }
        }
    }
}
