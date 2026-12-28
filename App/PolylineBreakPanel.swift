import SwiftUI

struct PolylineBreakPanel: View {
    let source: Polyline
    let commit: ([Polyline]) -> Void
    @State private var gap = false
    @State private var second = false
    @State private var firstText = ""
    @State private var secondText = ""
    @State private var command = ""
    @State private var error: String?
    @State private var path: PolylineBreak?
    @State private var drawing: Drawing?
    @State private var pieces = [Polyline]()
    @State private var kept = [Segment]()
    @State private var retained = 0.0

    private func preview() {
        pieces = []
        kept = []
        error = nil
        guard let path, let a = Double(firstText), !gap || Double(secondText) != nil else { return }
        do {
            let parts = try path.cut(a,gap ? Double(secondText) : nil)
            kept = try parts.flatMap { try $0.geometry().edges }
            retained = parts.reduce(0.0) { $0+(PolylineMeasures($1)?.length ?? 0) }
            pieces = parts
        } catch { self.error = error.localizedDescription }
    }

    private func input(_ prompt: String,_ value: Binding<String>) -> some View {
        LabeledContent(prompt) {
            TextField(prompt,text:value).multilineTextAlignment(.trailing)
                .keyboardType(.numbersAndPunctuation)
        }
    }

    private func canvas(_ path: PolylineBreak,_ d: Drawing) -> some View {
        GeometryReader { proxy in
            let camera = Camera()
            Canvas { context,size in
                func stroke(_ edges: [Segment],color: Color,width: CGFloat) {
                    var line = Path()
                    for edge in edges {
                        line.move(to:camera.screen(edge.a,in:d,size:size))
                        line.addLine(to:camera.screen(edge.b,in:d,size:size))
                    }
                    context.stroke(line,with:.color(color),lineWidth:width)
                }
                stroke(d.lines,color:pieces.isEmpty ? .secondary : .red,width:2)
                stroke(kept,color:.mint,width:3)
                if let a = d.lines.first?.a {
                    let origin = camera.screen(a,in:d,size:size)
                    context.draw(Text("起点").font(.caption2).foregroundColor(.primary),
                                 at:CGPoint(x:origin.x,y:origin.y-4),anchor:.bottom)
                }
                for (i,text) in [firstText,secondText].enumerated() where i == 0 || gap {
                    guard let distance = Double(text), let p = path.location(distance) else { continue }
                    let q = camera.screen(.init(p.x,p.y,source.z),in:d,size:size)
                    let dot = Path(ellipseIn:CGRect(x:q.x-5,y:q.y-5,width:10,height:10))
                    context.fill(dot,with:.color(i == 0 ? .orange : .blue))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { tap in
                let size = proxy.size
                let point = camera.model(tap,in:d,size:size)
                let reach = 22*d.extent/(0.86*Double(min(size.width,size.height)))
                guard let distance = path.nearest(point,within:reach) else {
                    error = "请点在路径附近，也可直接输入距离。"
                    return
                }
                if second && gap { secondText = String(distance) }
                else { firstText = String(distance); second = gap }
                preview()
            }
        }.frame(height:210)
    }

    var body: some View {
        Form {
            if let path, let drawing {
                Section {
                    Picker("方式",selection:$gap) {
                        Text("单点断开").tag(false)
                        Text("两点去除").tag(true)
                    }.pickerStyle(.segmented)
                    if gap {
                        Picker("当前选点",selection:$second) {
                            Text("第一点 · 橙色").tag(false)
                            Text("第二点 · 蓝色").tag(true)
                        }.pickerStyle(.segmented)
                    }
                    canvas(path,drawing)
                    Text("轻点中心线，或输入从起点沿路径量取的距离。绿色保留，红色去除。").font(.caption)
                    LabeledContent("总长",value:String(format:"%.10g",path.length))
                    input("第一点",$firstText)
                    if gap {
                        input("第二点",$secondText)
                        if source.closed {
                            Button("交换切点，改为保留另一段") {
                                let tmp = firstText
                                firstText = secondText
                                secondText = tmp
                            }
                        }
                    }
                } footer: {
                    Text(source.closed ? "闭合路径按绘制方向从第一点删到第二点。单点断开会在切点打开轮廓。" :
                         "开放路径去除两点之间的部分。单点断开会生成两条多段线。")
                }
                DisclosureGroup("命令行") {
                    TextField("BREAK 10 或 BREAK 10 25",text:$command)
                        .autocorrectionDisabled().textInputAutocapitalization(.characters)
                    Button("应用到预览") {
                        do {
                            let (a,b) = try path.parse(command)
                            gap = b != nil
                            firstText = String(a)
                            secondText = b.map { String($0) } ?? ""
                            preview()
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.orange) }
            if !pieces.isEmpty && error == nil {
                Section {
                    LabeledContent("保留总长",value:String(format:"%.10g",retained))
                    Button("保存为 \(pieces.count) 条开放多段线") { commit(pieces) }
                } footer: {
                    Text("同时保存当前路径的修改。几何编辑会清除拟合前的节点记录，可撤销。")
                }
            }
        }
        .navigationTitle("按距离断开").navigationBarTitleDisplayMode(.inline)
        .onChange(of:firstText) { _ in preview() }
        .onChange(of:secondText) { _ in preview() }
        .onChange(of:gap) { _ in second = false; preview() }
        .onAppear {
            guard drawing == nil else { return }
            do {
                let d = Drawing()
                path = try PolylineBreak(source)
                d.lines = try source.geometry().edges
                d.fit(buildIndices:false)
                drawing = d
            } catch { self.error = error.localizedDescription }
        }
    }
}
