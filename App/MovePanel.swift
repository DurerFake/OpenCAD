import SwiftUI

struct MovePanel: View {
    let selection: Segment
    let commit: (Edit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var dx = ""
    @State private var dy = "0"
    @State private var text = ""
    @State private var commandMode = false
    @State private var length = LengthInput()
    @State private var tool = LineTool.move
    @State private var axis = "X"
    private var command: String {
        if commandMode { return text }
        switch tool {
        case .lengthen: return length.command
        case .move,.copy: return "\(tool.rawValue) @\(dx),\(dy)"
        case .mirror: return "MIRROR \(axis)"
        case .erase: return "ERASE"
        default: return "\(tool.rawValue) \(dx)"
        }
    }
    private var preview: (Edit,Segment?)? {
        guard let edit = try? Edit(id:selection.id,command:command) else { return nil }
        var lines = [selection]
        do { try edit.apply(to:&lines) } catch { return nil }
        return (edit,lines.last)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("直线 #\(selection.id) · \(selection.layer)") {
                    Picker("方式",selection:$commandMode) {
                        Text("编辑面板").tag(false)
                        Text("命令行").tag(true)
                    }.pickerStyle(.segmented)
                    if commandMode {
                        TextField("MOVE @120,0",text:$text).autocorrectionDisabled().textInputAutocapitalization(.characters)
                        Text("MOVE @120,0 · COPY @5,0 · ERASE\nROTATE 90 · SCALE 2 · OFFSET 5 · MIRROR X\nLENGTHEN END DELTA 5 · LENGTHEN START TOTAL 80 · LENGTHEN END PERCENT 150").font(.caption)
                    } else {
                        Picker("操作",selection:$tool) {
                            ForEach(LineTool.allCases,id:\.self) { Text($0.title).tag($0) }
                        }
                        switch tool {
                        case .lengthen:
                            LengthControls(input:$length,current:hypot(selection.b.x-selection.a.x,selection.b.y-selection.a.y),allowCommand:false)
                        case .move,.copy:
                            TextField("X 位移",text:$dx).keyboardType(.numbersAndPunctuation)
                            TextField("Y 位移",text:$dy).keyboardType(.numbersAndPunctuation)
                        case .erase: Text("将从本地工作副本删除这条直线。")
                        case .mirror:
                            Picker("过起点的镜像轴",selection:$axis) {
                                Text("水平").tag("X")
                                Text("垂直").tag("Y")
                            }
                        default:
                            TextField(tool == .offset ? "左偏距离，负值向右" : tool == .scale ? "以起点缩放的倍数" : "绕起点逆时针角度",text:$dx).keyboardType(.numbersAndPunctuation)
                        }
                    }
                }
                if let (edit, result) = preview {
                    if let result {
                        Section("结果坐标 · 图纸单位") {
                            LabeledContent("长度",value:String(format:"%.9g",hypot(result.b.x-result.a.x,result.b.y-result.a.y)))
                            ForEach([result.a,result.b],id:\.self) { p in
                                Text(String(format:"X %.6f   Y %.6f",p.x,p.y)).font(.subheadline.monospacedDigit())
                            }
                        }
                    }
                    Button("确认\(edit.tool?.title ?? "修改")并保存到本机") { dismiss(); commit(edit) }
                } else { Text("请输入有效的操作参数。") }
            }.navigationTitle("编辑直线").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("取消") { dismiss() } }
        }
    }
}

enum PickMode: String {
    case arrayGuide = "点选阵列路径"
    case spline = "点选平面样条曲线"
    case group = "点选基准图元，再框选或点选其他图元"
    case curve = "点选独立的圆或圆弧"
    case properties = "点选直线、圆、圆弧或多段线"
    case dimension = "点选要标注的直线、圆或圆弧"
    case region = "轻点可见圆或闭合多段线内部"
    case hatch = "点选圆或闭合多段线"
    case line = "选择直线", pair = "先选要修改的直线、圆或圆弧", block = "点选图块边线", array = "选阵列源或成员", poly = "点选多段线"
}
extension Camera {
    func pickLine(_ point: CGPoint, in d: Drawing, size: CGSize, hidden: Set<String>, mode: PickMode = .line) -> Segment? {
        var best: Segment?
        var distance: CGFloat = 18
        let window = pickWindow(point,in:d,size:size,reach:18)
        for index in PickIndex.query(d.lineIndex,window,count:d.lines.count) {
            let line = d.lines[index]
            guard d.visible(line.layer,block:line.block,hidden:hidden), line.a.z == line.b.z else { continue }
            switch mode {
            case .arrayGuide:
                guard line.block == nil, d.owners[line.id] == nil,
                      line.kind == "LINE" || d.arcs[line.id] != nil ||
                      d.circles[line.id] != nil || d.polylines[line.id] != nil else { continue }
            case .array,.group: guard d.supportsArray(d.arrayObject(line)) else { continue }
            case .dimension where line.kind == "LINE": guard line.block == nil else { continue }
            case .pair where line.kind == "LINE": guard line.block == nil else { continue }
            case .curve,.dimension,.pair:
                guard line.block == nil, line.kind == "CIRCLE" || line.kind == "ARC",
                      d.circles[line.id] != nil || d.arcs[line.id] != nil else { continue }
            case .properties: guard d.supportsProperties(line), d.owners[line.id] == nil else { continue }
            case .hatch:
                guard line.block == nil, d.polylines[line.id]?.closed == true ||
                      (line.kind == "CIRCLE" && d.circles[line.id] != nil) else { continue }
            case .block: guard line.block != nil else { continue }
            case .spline: guard line.block == nil, d.splines[line.id]?.segmentKind == line.kind else { continue }
            case .poly: guard line.block == nil, d.polylines[line.id] != nil else { continue }
            default: guard line.kind == "LINE" else { continue }
            }
            let a = screen(line.a,in:d,size:size)
            let b = screen(line.b,in:d,size:size)
            let dx = b.x-a.x, dy = b.y-a.y
            let dot = (point.x-a.x)*dx + (point.y-a.y)*dy
            let t = min(1,max(0,dot/max(1e-10,dx*dx+dy*dy)))
            let delta = hypot(a.x+t*dx-point.x,a.y+t*dy-point.y)
            if delta < distance { best = line; distance = delta }
        }
        return mode == .array || mode == .group ? best.map { d.arrayObject($0) } : best
    }
}
