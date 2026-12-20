import SwiftUI

struct BlockPanel: View {
    let drawing: Drawing
    let line: Segment
    let index: Int
    let commit: (Edit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var level = 0
    @State private var all = false
    @State private var member = false
    @State private var dx = "0"
    @State private var dy = "0"
    @State private var angle = "0"
    @State private var scale = "1"
    @State private var preview: BlockEdit?
    @State private var before = [Segment]()
    @State private var after = [Segment]()
    @State private var count = 0
    @State private var error: String?

    private var nodes: [Int] { drawing.ancestry(index) }
    private var node: Int { nodes[level] }
    private var change: BlockEdit? {
        guard let x = Double(dx), let y = Double(dy), let a = Double(angle), let k = Double(scale) else { return nil }
        return BlockEdit(definition:drawing.blocks[node].definition,
                         path:all ? nil : drawing.referencePath(node),
                         member:member && node == index ? line.id : nil,
                         dx:x,dy:y,degrees:a,scale:k)
    }

    private func prepare() {
        error = nil
        preview = nil
        guard let change else { error = "请输入数字。"; return }
        do {
            count = try drawing.targets(change).count
            var history = drawing.history
            history.done.append(Edit(block:change))
            let d = try drawing.replay(history)
            var old = [Segment](), new = [Segment]()
            for (a,b) in zip(drawing.lines,d.lines) where a.block != nil && (a.a != b.a || a.b != b.b) {
                old.append(a)
                new.append(b)
            }
            guard !old.isEmpty else { error = "没有发生可见的边线变化。"; return }
            before = old
            after = new
            preview = change
        } catch { self.error = error.localizedDescription }
    }

    private func field(_ name: String, _ value: Binding<String>) -> some View {
        HStack {
            Text(name)
            TextField(name,text:value).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("选择修改范围") {
                    Picker("图块层级",selection:$level) {
                        ForEach(nodes.indices,id:\.self) { i in
                            Text("第 \(i+1) 层 · 定义 #\(drawing.blocks[nodes[i]].definition)").tag(i)
                        }
                    }
                    if node == index && line.kind == "BLOCK_LINE" {
                        Toggle("仅调整选中直线",isOn:$member)
                    }
                    Picker("实例",selection:$all) {
                        Text("仅此实例").tag(false)
                        Text("全部同定义实例").tag(true)
                    }.pickerStyle(.segmented)
                    Text("引用路径  " + drawing.referencePath(node).map { String($0,radix:16,uppercase:true) }.joined(separator:" → "))
                        .font(.caption.monospaced())
                }
                Section("使用图块局部坐标，围绕块基点变换") {
                    field("X 位移",$dx)
                    field("Y 位移",$dy)
                    field("逆时针角度 (°)",$angle)
                    field("等比缩放",$scale)
                    Button("预览修改") { prepare() }
                    if let error { Text(error).foregroundStyle(.orange) }
                }
                if let preview, preview == change {
                    Section("影响 \(count) 个实例 · 灰色原边线，绿色修改后") {
                        Canvas { context,size in
                            let d = Drawing()
                            d.lines = before + after
                            d.fit()
                            for (i,edge) in d.lines.enumerated() {
                                var path = Path()
                                path.move(to:Camera().screen(edge.a,in:d,size:size))
                                path.addLine(to:Camera().screen(edge.b,in:d,size:size))
                                context.stroke(path,with:.color(i < before.count ? .gray : .mint),lineWidth:2)
                            }
                        }.frame(height:165)
                        Button("确认修改 \(count) 个实例") { commit(Edit(block:preview)); dismiss() }
                    }
                }
                Text("部分文本 DXF 支持图块与块内直线变换导出。单独修改内部成员时，DXF 导出会创建独立定义。部分 R2000 DWG 支持顶层实例变换。修改嵌套实例或块内直线时，DWG 仅支持“全部同定义实例”。").font(.footnote)
            }
            .navigationTitle("图块编辑").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
        }
    }
}
