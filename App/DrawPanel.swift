import SwiftUI

struct DrawPanel: View {
    let drawing: Drawing
    let hidden: Set<String>
    private var layers: [String] { drawing.layers }
    let commit: (Edit,String) -> Void
    @State private var kind = ShapeKind.line
    @State private var layer = "0"
    @State private var start = ""
    @State private var end = ""
    @State private var threePoints = false
    @State private var startAngle = ""
    @State private var endAngle = ""
    @State private var through = ""
    @State private var command = ""
    @State private var manual = false
    @Environment(\.dismiss) private var close
    private var text: String {
        if manual { return command }
        if kind == .arc {
            if threePoints { return "ARC \(start) \(through) \(end)" }
            return "ARC \(start) \(end) \(startAngle) \(endAngle)"
        }
        return "\(kind.rawValue) \(start) \(end)"
    }
    private var radial: Bool { kind == .circle || (kind == .arc && !threePoints) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("方式",selection:$manual) {
                        Text("绘图面板").tag(false)
                        Text("命令行").tag(true)
                    }.pickerStyle(.segmented)
                    Picker("图层",selection:$layer) {
                        ForEach(Set(layers + ["0"]).sorted(),id:\.self) { Text($0).tag($0) }
                    }
                    NavigationLink("在图纸上点选绘制") {
                        TouchDrawPanel(drawing:drawing,hidden:hidden,layer:layer) { edit in
                            close()
                            commit(edit,layer)
                        }
                    }.disabled(!drawing.editable(layer)).accessibilityIdentifier("draw.touch")
                    if !drawing.editable(layer) { Text("图层已锁定，请选择其他图层。") }
                }
                Section {
                    if manual {
                        TextField("LINE 0,0 @120,0",text:$command)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    } else {
                        Picker("图形",selection:$kind) {
                            ForEach(ShapeKind.allCases,id:\.self) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented)
                        Menu("绘制样条曲线") {
                            Button("开放拟合") { command = "SPLINE FIT 0,0 50,30 100,0"; manual = true }
                            Button("闭合拟合") { command = "SPLINE FIT 0,0 50,0 50,30 0,30 C"; manual = true }
                            Button("周期控制点") { command = "SPLINE CV 3 0,0 50,0 50,30 0,30 P"; manual = true }
                        }
                        Button("绘制正多边形") {
                            command = "POLYGON 6 0,0 I 10"
                            manual = true
                        }
                        Button("绘制多段线") {
                            command = "PLINE 0,0 100,0 100,50 C"
                            manual = true
                        }
                        if kind == .arc {
                            Picker("画弧方式",selection:$threePoints) {
                                Text("圆心与角度").tag(false)
                                Text("三点").tag(true)
                            }.onChange(of:threePoints) { _ in end = "" }
                        }
                        TextField(radial ? "圆心 x,y" : "起点 x,y",text:$start).keyboardType(.numbersAndPunctuation)
                        if kind == .arc && threePoints {
                            TextField("经过点 x,y",text:$through).keyboardType(.numbersAndPunctuation)
                        }
                        TextField(radial ? "半径" : (kind == .arc ? "终点 x,y" : "终点 x,y 或 @dx,dy"),text:$end)
                            .keyboardType(.numbersAndPunctuation)
                        if kind == .arc && !threePoints {
                            TextField("起始角（度）",text:$startAngle).keyboardType(.numbersAndPunctuation)
                            TextField("终止角（度）",text:$endAngle).keyboardType(.numbersAndPunctuation)
                            Text("从正 X 轴起算，逆时针绘制。").font(.caption)
                        }
                    }
                } footer: {
                    Text("LINE 0,0 @120,0\nRECTANG 10,10 80,60\nCIRCLE 30,40 12\nARC 0,0 10 330 30\nARC 10,0 0,10 -10,0\nSPLINE FIT 0,0 50,30 100,0\nSPLINE CV 2 10,0 10,10,0.7071 0,10\nCV 的第三个数为权重。末尾 C 闭合，CV 末尾 P 生成周期曲线，无需重复起点。\nPOLYGON 6 0,0 I 10 30\nI 内接或 C 外切，末尾为可选旋转角。\nPOLYGON 6 E 0,0 @10,0 指定边，向左构造。\nPLINE 0,0 10,0 A 15,5 20,0 T 25,5 C\nA 经过点 终点，T 相切弧终点。C 可代替终点闭合。\nPLINE 0,0 50,0,1 @0,50 C\n第三个数为出段凸度，C 表示闭合。末尾可加 FIT 或 SPLINE 0.1 拟合。").font(.caption.monospaced())
                }
                if !drawing.editable(layer) { EmptyView() } else if let primitive = try? Primitive(text,layer:layer) {
                    Section("预览") {
                        Canvas { context,size in
                            let lines = primitive.segments(id:1)
                            let d = Drawing()
                            d.lines = lines
                            d.fit()
                            let view = Camera()
                            var path = Path()
                            for line in lines {
                                path.move(to:view.screen(line.a,in:d,size:size))
                                path.addLine(to:view.screen(line.b,in:d,size:size))
                            }
                            context.stroke(path,with:.color(.mint),lineWidth:2)
                        }.frame(height:130)
                        Button("添加到本地工作副本") { close(); commit(Edit(create:primitive),layer) }
                    }
                } else if manual, let spline = try? CADSpline.parse(text,layer:layer),
                          let lines = try? spline.geometry() {
                    Section("样条曲线预览") {
                        PatternPreview(group:spline.controlEdges,copies:lines).frame(height:180)
                        Button("添加到本地工作副本") { close(); commit(Edit(spline:spline),layer) }
                    }
                } else if manual, let poly = try? Polyline.parse(text,layer:layer) {
                    Section("多段线预览") {
                        PolyCanvas(shape:poly,index:.constant(0))
                        Button("添加到本地工作副本") {
                            close()
                            commit(Edit(poly:PolyChange(remove:[],add:[poly])),layer)
                        }
                    }
                }
            }.navigationTitle("二维绘图").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("取消") { close() } }
        }
    }
}
