import SwiftUI

struct GroupPanel: View {
    let drawing: Drawing
    let hidden: Set<String>
    let camera: Camera
    let commit: (Edit) -> Void
    @State private var group: [Segment]
    @State private var selecting = false
    @State private var tool: LineTool? = .move
    @State private var guide = AlignmentGuide()
    @State private var aligning = false
    @State private var dx = ""
    @State private var dy = "0"
    @State private var x: String
    @State private var y: String
    @State private var degrees = "90"
    @State private var factor = "2"
    @State private var typed = false
    @State private var input = ""
    @Environment(\.dismiss) private var dismiss

    init(source: Segment,drawing: Drawing,hidden: Set<String>,camera: Camera,commit: @escaping (Edit) -> Void) {
        self.drawing = drawing
        self.hidden = hidden
        self.camera = camera
        self.commit = commit
        _group = State(initialValue:[source])
        let p = drawing.arrayAnchor(source)
        _x = State(initialValue:String(p.x))
        _y = State(initialValue:String(p.y))
    }

    private var command: String {
        if typed { return input }
        guard let tool else { return guide.command }
        switch tool {
        case .erase: return "ERASE"
        case .rotate: return "ROTATE \(x),\(y) \(degrees)"
        case .scale: return "SCALE \(x),\(y) \(factor)"
        default: return "\(tool.rawValue) @\(dx),\(dy)"
        }
    }

    private func preview() throws -> (Edit,[Segment],[Segment]) {
        if !typed && tool == nil && !guide.complete { throw CADFailure(reason:guide.prompt) }
        let edit = try GroupTransform.edit(command,group:group,drawing:drawing)
        let before = drawing.arrayEdges(group).filter { $0.kind != "LOCAL_DIMENSION" }
        if edit.removal != nil { return (edit,before,[]) }
        if let change = edit.group {
            if change.window != nil {
                var history = drawing.history
                history.done.append(edit)
                let result = try drawing.replay(history)
                let ids = Set(group.map { $0.id })
                let after = result.lines.filter { ids.contains(result.arrayID($0)) && $0.kind != "LOCAL_DIMENSION" }
                return (edit,before,after)
            }
            let after = try before.map { edge in
                Segment(id:0,layer:edge.layer,kind:edge.kind,a:try change.point(edge.a),b:try change.point(edge.b))
            }
            return (edit,before,after)
        }
        guard let pattern = edit.pattern else { throw GroupTransform.invalid }
        let copy = try pattern.geometry(of:group,in:drawing,limit:1000000-drawing.lines.count)
        return (edit,before,copy.lines)
    }

    private func field(_ title: String,_ value: Binding<String>) -> some View {
        HStack {
            Text(title)
            TextField(title,text:value).multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
        }
    }

    private var parameters: some View {
        Section("变换参数") {
            Picker("方式",selection:$typed) {
                Text("编辑面板").tag(false)
                Text("命令行").tag(true)
            }.pickerStyle(.segmented)
            if typed {
                TextField("MOVE @10,5",text:$input).autocorrectionDisabled().textInputAutocapitalization(.characters)
                Text("MOVE @10,5 · COPY @20,0\nROTATE 0,0 90 · SCALE 5,5 2 · ERASE").font(.caption.monospaced())
                Text("STRETCH 8,-1 12,11 @5,0").font(.caption.monospaced())
                Text("拉伸只作用于已选对象的框内控制点。").font(.caption)
                Text("ALIGN 0,0 5,2 10,0 5,22 Y").font(.caption.monospaced())
                Text("按源点、目标点顺序输入。一对点平移，两对点旋转对齐，末尾加 Y 才按长度缩放。").font(.caption)
                Text("旋转和缩放省略基点坐标时使用基准图元的锚点。").font(.caption)
            } else {
                Picker("操作",selection:$tool) {
                    ForEach([LineTool.move,.copy,.rotate,.scale,.erase],id:\.self) { Text($0.title).tag(Optional($0)) }
                    Text("对齐").tag(nil as LineTool?)
                }.pickerStyle(.menu)
                if tool == nil {
                    Button { aligning = true } label: {
                        Label(guide.complete ? "修改参考点" : "在图纸上选择参考点",systemImage:"scope")
                    }
                    if guide.points.count == 4 {
                        Toggle("按目标长度等比缩放",isOn:$guide.scale)
                    }
                    if guide.complete { Text(guide.command).font(.caption.monospaced()).textSelection(.enabled) }
                    Text("一对点只平移。两对点以第一对重合，第二对确定方向。默认保持原尺寸。").font(.caption)
                } else if tool == .erase {
                    Text("支持直线、圆、圆弧、平面样条与轻量多段线。整组可撤销，原图保持不变。").font(.caption)
                } else if tool == .rotate || tool == .scale {
                    field("基点 X",$x)
                    field("基点 Y",$y)
                    if tool == .rotate { field("逆时针角度",$degrees) }
                    else { field("比例",$factor) }
                } else {
                    field("X 位移",$dx)
                    field("Y 位移",$dy)
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("同一标高的二维对象") {
                    Button { selecting = true } label: {
                        Label("点选或框选 · 已选 \(group.count) 个",systemImage:"rectangle.dashed")
                    }
                    Text("支持直线、圆、圆弧、平面样条、多段线和顶层图块。复制只生成独立几何与图块实例，不复制本地尺寸或外部填充关联。").font(.caption)
                }
                parameters
                switch Result(catching:preview) {
                case .success(let result):
                    Section(result.0.removal == nil ? "线框预览 · 橙色为原位置，绿色为结果" : "橙色对象将从工作副本删除") {
                        if command.uppercased().split(whereSeparator:{ $0.isWhitespace }).first == "ALIGN",
                           let change = result.0.group {
                            Text(String(format:"位移 (%.8g, %.8g) · 旋转 %.8g° · 比例 %.8g",
                                        change.offset.x,change.offset.y,change.degrees,change.factor))
                                .font(.caption.monospacedDigit())
                        }
                        PatternPreview(group:result.1,copies:result.2).frame(height:190)
                        if result.0.removal != nil {
                            Button("从工作副本删除 \(group.count) 个对象",role:.destructive) {
                                commit(result.0)
                                dismiss()
                            }
                            Text("部分文本 DXF 和 R2000 DWG 可导出删除结果。无法验证引用时仅保留本地修改。").font(.caption)
                        } else {
                            Button("确认变换并保存到本机") { commit(result.0); dismiss() }
                        }
                    }
                case .failure(let error):
                    Text(error.localizedDescription).foregroundStyle(.orange)
                }
            }
            .navigationTitle("多选变换").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
            .fullScreenCover(isPresented:$aligning) {
                AlignmentPicker(drawing:drawing,hidden:hidden,elevation:group[0].a.z,
                                camera:camera,guide:guide) { guide = $0 }
            }
            .fullScreenCover(isPresented:$selecting) {
                PatternSelection(drawing:drawing,hidden:hidden,primary:group[0],camera:camera,group:group) { group = $0 }
            }
        }
    }
}
