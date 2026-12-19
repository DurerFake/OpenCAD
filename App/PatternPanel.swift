import SwiftUI

struct PatternPanel: View {
    let source: Segment
    let previous: LinePattern?
    let commit: (Edit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var spec: LinePattern
    @State private var path: String

    init(source: Segment, previous: LinePattern?, commit: @escaping (Edit) -> Void) {
        self.source = source
        self.previous = previous
        self.commit = commit
        let defaults = previous ?? LinePattern()
        _spec = State(initialValue:defaults)
        _path = State(initialValue:defaults.vertices.map { "\($0.x),\($0.y)" }.joined(separator:" "))
    }

    private func build() throws -> (LinePattern,[Segment]) {
        var next = spec
        if next.mode == .path {
            next.vertices = try path.split(whereSeparator:{ $0.isWhitespace }).map { token in
                let xy = token.split(separator:",",omittingEmptySubsequences:false)
                guard xy.count == 2, let x = Double(xy[0]), let y = Double(xy[1]) else {
                    throw CADFailure(reason:"每个顶点用 X,Y 表示，空格分隔。")
                }
                return SIMD2<Double>(x,y)
            }
        }
        next = try next.prepared(previous:previous)
        return (next,try next.copies(of:source))
    }

    private func number(_ name: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(name)
            TextField(name,value:value,format:.number.precision(.fractionLength(0...12)))
                .multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
        }
    }

    private var parameters: some View {
        Section("包含源直线") {
            Picker("排列方式",selection:$spec.mode) {
                ForEach(PatternMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Stepper("\(spec.mode == .grid ? "列数" : "数量")  \(spec.count)",value:$spec.count,in:1...4096)
            if spec.mode == .grid {
                Stepper("行数  \(spec.rows)",value:$spec.rows,in:1...4096)
                number("列间距", $spec.dx)
                number("行间距", $spec.dy)
            } else {
                if spec.mode == .polar {
                    number("圆心 X", $spec.centerX)
                    number("圆心 Y", $spec.centerY)
                    number("总角度 (°)", $spec.sweep)
                    Text("正数逆时针，负数顺时针。整圈不重复起点。").font(.caption)
                } else {
                    TextField("100,0 100,50",text:$path,axis:.vertical)
                        .keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                    Text("以源直线起点为原点，输入各顶点的相对坐标，空格分隔。按路径长度等分。").font(.caption)
                }
                Toggle("随方向旋转",isOn:$spec.rotate)
            }
            Toggle("关联阵列",isOn:$spec.linked)
            Text(spec.linked ? "选中任一成员可修改参数。修改源直线会更新整个阵列。" :
                "确认后每条直线可独立编辑，原有关联将解除。").font(.caption)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                parameters
                switch Result(catching:build) {
                case .success(let value):
                    Section("预览 · 共 \(value.1.count+1) 条 · 橙色为源直线") {
                        PatternPreview(source:source,copies:value.1).frame(height:190)
                        Button(previous == nil ? "创建阵列" : "更新阵列") {
                            commit(Edit(source:source.id,pattern:value.0))
                            dismiss()
                        }
                    }
                case .failure(let error):
                    Text(error.localizedDescription).foregroundStyle(.orange)
                }
                Text("关联阵列保存在本机。普通阵列仅在部分文本 DXF 中可导出。").font(.footnote)
            }
            .navigationTitle("直线阵列").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
        }
    }
}

private struct PatternPreview: View {
    let source: Segment
    let copies: [Segment]
    var body: some View {
        Canvas { context,size in
            let drawing = Drawing()
            drawing.lines = copies + [source]
            drawing.fit()
            let camera = Camera()
            for line in drawing.lines {
                var path = Path()
                path.move(to:camera.screen(line.a,in:drawing,size:size))
                path.addLine(to:camera.screen(line.b,in:drawing,size:size))
                context.stroke(path,with:.color(line.id == source.id ? .orange : .mint),lineWidth:2)
            }
        }
    }
}
