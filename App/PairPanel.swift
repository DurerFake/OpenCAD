import SwiftUI

struct PairPanel: View {
    let first, second: Segment
    let drawing: Drawing
    let commit: (Edit) -> Void
    @State private var operation = PairTool.trim
    @State private var startA = false
    @State private var startB = false
    @State private var amount = ""
    @Environment(\.dismiss) private var close

    private var result: (Edit,[Segment])? {
        let pair = LinePair(first:first.id,second:second.id,firstStart:startA,secondStart:startB,
                            tool:operation,amount:operation.corner ? (Double(amount) ?? 0) : 0)
        let edit = Edit(pair:pair)
        var lines = [first,second]
        do { try edit.apply(to:&lines) } catch { return nil }
        return (edit,lines)
    }
    var body: some View {
        if first.kind == "LINE" && second.kind == "LINE" {
            linePanel
        } else {
            CurveCutPanel(first:first,second:second,drawing:drawing,commit:commit)
        }
    }
    private var linePanel: some View {
        NavigationStack {
            Form {
                Picker("操作",selection:$operation) {
                    ForEach(PairTool.allCases,id:\.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Section("选择需要移动的端点") {
                    endpoint(first,selection:$startA)
                    if operation.corner {
                        endpoint(second,selection:$startB)
                        TextField(operation == .round ? "圆角半径" : "等距倒角距离",text:$amount)
                            .keyboardType(.decimalPad)
                    } else { Text("第二条线作为边界，保持原位。") }
                }
                if let (edit,preview) = result {
                    Section("结果预览") {
                        Canvas { context,size in
                            let d = Drawing()
                            d.lines = preview + [first,second]
                            d.fit()
                            for line in d.lines {
                                var path = Path()
                                path.move(to:Camera().screen(line.a,in:d,size:size))
                                path.addLine(to:Camera().screen(line.b,in:d,size:size))
                                context.stroke(path,with:.color(.gray.opacity(0.6)),lineWidth:1)
                            }
                            for line in preview {
                                var path = Path()
                                path.move(to:Camera().screen(line.a,in:d,size:size))
                                path.addLine(to:Camera().screen(line.b,in:d,size:size))
                                context.stroke(path,with:.color(.mint),lineWidth:2)
                            }
                        }.frame(height:170)
                        Button("确认\(operation.title)") { close(); commit(edit) }
                    }
                } else { Text("请检查两条线的交点、所选端点和距离。").foregroundStyle(.secondary) }
            }.navigationTitle("双线编辑").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("取消") { close() } }
        }
    }
    private func endpoint(_ line: Segment, selection: Binding<Bool>) -> some View {
        Picker("直线 #\(line.id)",selection:selection) {
            Text(String(format:"起点 %.3f, %.3f",line.a.x,line.a.y)).tag(true)
            Text(String(format:"终点 %.3f, %.3f",line.b.x,line.b.y)).tag(false)
        }
    }
}
