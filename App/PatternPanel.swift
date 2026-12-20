import SwiftUI

struct PatternPanel: View {
    let source: Segment
    let previous: LinePattern?
    let drawing: Drawing
    let hidden: Set<String>
    let camera: Camera
    @State private var group: [Segment]
    @State private var selecting = false
    let commit: (Edit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var spec: LinePattern
    @State private var path: String

    init(source: Segment, previous: LinePattern?, drawing: Drawing, hidden: Set<String>, camera: Camera, commit: @escaping (Edit) -> Void) {
        self.source = source
        self.previous = previous
        self.commit = commit
        self.drawing = drawing
        self.hidden = hidden
        self.camera = camera
        let ids = previous?.members ?? []
        let wanted = Set(ids)
        var members = [UInt64:Segment]()
        if !ids.isEmpty {
            for line in drawing.lines where wanted.contains(line.id) { members[line.id] = line }
        }
        _group = State(initialValue:[source]+ids.compactMap { members[$0] })
        let defaults = previous ?? LinePattern()
        _spec = State(initialValue:defaults)
        _path = State(initialValue:defaults.vertices.map { "\($0.x),\($0.y)" }.joined(separator:" "))
    }

    private func build() throws -> (LinePattern,[Segment]) {
        var next = spec
        let ids = group.dropFirst().map { $0.id }
        next.additional = ids.isEmpty ? nil : ids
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
        return (next,try next.geometry(of:group,in:drawing,limit:1000000-drawing.lines.count).lines)
    }

    private func number(_ name: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(name)
            TextField(name,value:value,format:.number.precision(.fractionLength(0...12)))
                .multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
        }
    }

    private var parameters: some View {
        Section("阵列参数 · 数量包含源组") {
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
                    Text("以基准图元的基点为原点，输入各顶点的相对坐标，空格分隔。按路径长度等分。").font(.caption)
                }
                Toggle("随方向旋转",isOn:$spec.rotate)
            }
            Toggle("关联阵列",isOn:$spec.linked)
            Text(spec.linked ? "选中任一成员可修改参数。修改任一源图元会更新对应副本。" :
                "确认后每个图元可独立编辑，原有关联将解除。").font(.caption)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("源对象") {
                    Button { selecting = true } label: {
                        Label("点选或框选图元 · 已选 \(group.count) 个",systemImage:"rectangle.dashed")
                    }
                    Text("支持直线、圆、圆弧和多段线。首选圆以圆心为基点，其余以起点为基点。").font(.caption)
                }
                parameters
                switch Result(catching:build) {
                case .success(let value):
                    Section("预览 · 共 \(value.0.ids.count+group.count) 个 · 橙色为源图元") {
                        PatternPreview(group:drawing.arrayEdges(group),copies:value.1).frame(height:190)
                        Button(previous == nil ? "创建阵列" : "更新阵列") {
                            commit(Edit(source:source.id,pattern:value.0))
                            dismiss()
                        }
                    }
                case .failure(let error):
                    Text(error.localizedDescription).foregroundStyle(.orange)
                }
                Text("关联阵列保存在本机。可将普通阵列导出至部分文本 DXF 和 R2000 DWG。").font(.footnote)
            }
            .fullScreenCover(isPresented:$selecting) {
                PatternSelection(drawing:drawing,hidden:hidden,primary:source,camera:camera,group:group) {
                    group = $0
                }
            }
            .navigationTitle("图元阵列").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
        }
    }
}

private struct PatternPreview: View {
    let group: [Segment]
    let copies: [Segment]
    var body: some View {
        Canvas { context,size in
            let drawing = Drawing()
            drawing.lines = copies + group
            let sources = Set(group.map { $0.id })
            drawing.fit(buildIndices:false)
            let camera = Camera()
            for line in drawing.lines {
                var path = Path()
                path.move(to:camera.screen(line.a,in:drawing,size:size))
                path.addLine(to:camera.screen(line.b,in:drawing,size:size))
                context.stroke(path,with:.color(sources.contains(line.id) ? .orange : .mint),lineWidth:2)
            }
        }
    }
}
