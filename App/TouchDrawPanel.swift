import SwiftUI

extension Camera {
    func draftingPoint(_ tap: CGPoint,in d: Drawing,size: CGSize,hidden: Set<String>,snap: SnapKind?) throws -> SIMD2<Double> {
        guard let snap else { return model(tap,in:d,size:size) }
        guard let p = nearest(tap,in:d,size:size,hidden:hidden,snap:snap) else {
            throw CADFailure(reason:"未捕捉到\(snap.rawValue)，请放大或改为自由取点。")
        }
        guard p.z == 0 else { throw CADFailure(reason:"捕捉点不在 Z=0 平面，未添加。") }
        return SIMD2(p.x,p.y)
    }
}

struct TouchDrawPanel: View {
    let drawing: Drawing
    let hidden: Set<String>
    let layer: String
    let commit: (Edit) -> Void
    @State private var draft = TouchDraft()
    @State private var snap: SnapKind?
    @State private var ortho = false
    @State private var camera = Camera()
    @State private var input = ""
    @State private var message: String?
    @GestureState private var drag = CGSize.zero
    @GestureState private var scale: CGFloat = 1
    @FocusState private var entering: Bool

    private func adjusted(_ delta: CGSize,_ factor: CGFloat) -> Camera {
        var view = camera
        view.zoom = min(2000,max(0.02,camera.zoom*Double(factor)))
        let ratio = CGFloat(view.zoom/camera.zoom)
        view.offset.width = view.offset.width*ratio+delta.width
        view.offset.height = view.offset.height*ratio+delta.height
        return view
    }

    private var prompt: String {
        if draft.full { return "确认预览或撤回上一个点" }
        let first = draft.points.isEmpty
        switch draft.tool {
        case .rectangle: return first ? "第一角点" : "对角点"
        case .circle: return first ? "圆心" : "圆周上一点"
        case .polygon where draft.mode != .edge:
            return first ? "中心" : draft.mode == .vertex ? "顶点" : "边中点"
        case .arc where draft.points.count == 1: return "经过点"
        case .path where first: return "起点"
        case .path where draft.segment == .arc: return draft.through == nil ? "选择弧上经过点" : "选择弧终点或闭合"
        case .path where draft.segment == .tangent: return "选择相切弧终点或闭合"
        case .path: return "第 \(draft.points.count+1) 个顶点"
        default: return first ? "起点" : "终点"
        }
    }

    private func enterPoint() {
        do {
            let p = try TouchDraft.coordinate(input,from:draft.reference)
            try draft.add(p)
            input = ""
            entering = false
            message = nil
        } catch { message = error.localizedDescription }
    }

    private var controls: some View {
        VStack(spacing:4) {
            HStack {
                Picker("工具",selection:$draft.tool) {
                    ForEach(DraftTool.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.onChange(of:draft.tool) { _ in
                    draft = TouchDraft(tool:draft.tool)
                    input = ""
                    message = nil
                }
                Spacer()
                Picker("捕捉",selection:$snap) {
                    Text("自由取点").tag(nil as SnapKind?)
                    ForEach(SnapKind.allCases.filter { $0 != .surface },id:\.self) { Text($0.rawValue).tag(Optional($0)) }
                }.onChange(of:snap) { _ in message = nil }
            }
            if draft.tool == .polygon {
                HStack {
                    Picker("构造",selection:$draft.mode) {
                        ForEach(PolygonMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }
                    Stepper("\(draft.sides) 边",value:$draft.sides,in:3...1024)
                }
            }
            if draft.tool == .line || draft.tool == .path {
                HStack {
                    if draft.tool == .path {
                        Picker("下一段",selection:$draft.segment) {
                            ForEach(DraftSegment.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                        }.disabled(draft.through != nil || draft.closed)
                            .onChange(of:draft.segment) { _ in message = nil }
                        Button("闭合") {
                            do { try draft.closePath(); message = nil }
                            catch { message = error.localizedDescription }
                        }.disabled(draft.points.count < 2 || draft.closed || !input.isEmpty)
                    }
                    Toggle("正交",isOn:$ortho).disabled(snap != nil || draft.segment != .straight || draft.closed)
                }.toggleStyle(.button)
            }
        }.padding(.horizontal)
    }

    private func canvas(_ edges: [Segment]) -> some View {
        GeometryReader { proxy in
            let view = adjusted(drag,scale)
            Viewport(drawing:drawing,hidden:hidden,camera:view)
                .overlay { TextOverlay(drawing:drawing,camera:view,hidden:hidden,query:"") }
                .overlay {
                    Canvas { context,size in
                        var path = Path()
                        for line in edges {
                            path.move(to:view.screen(line.a,in:drawing,size:size))
                            path.addLine(to:view.screen(line.b,in:drawing,size:size))
                        }
                        context.stroke(path,with:.color(.mint),lineWidth:2)
                        var guide = Path()
                        for (i,p) in draft.points.enumerated() {
                            let q = view.screen(.init(p.x,p.y,0),in:drawing,size:size)
                            if i == 0 { guide.move(to:q) } else { guide.addLine(to:q) }
                            context.fill(Path(ellipseIn:CGRect(x:q.x-4,y:q.y-4,width:8,height:8)),with:.color(.orange))
                        }
                        if let through = draft.through, let last = draft.points.last {
                            let q = view.screen(.init(through.x,through.y,0),in:drawing,size:size)
                            guide = Path()
                            guide.move(to:view.screen(.init(last.x,last.y,0),in:drawing,size:size))
                            guide.addLine(to:q)
                            context.fill(Path(ellipseIn:CGRect(x:q.x-4,y:q.y-4,width:8,height:8)),with:.color(.orange))
                        }
                        if draft.through != nil || edges.isEmpty || draft.tool == .circle || draft.tool == .polygon {
                            context.stroke(guide,with:.color(.orange),style:StrokeStyle(lineWidth:1,dash:[4,4]))
                        }
                    }.allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture().updating($drag) { value,state,_ in state = value.translation }
                    .onEnded { camera = adjusted($0.translation,1) })
                .simultaneousGesture(MagnificationGesture().updating($scale) { value,state,_ in state = value }
                    .onEnded { camera = adjusted(.zero,$0) })
                .onTapGesture { p in
                    entering = false
                    guard !draft.full, input.isEmpty else { return }
                    do {
                        let point = try camera.draftingPoint(p,in:drawing,size:proxy.size,hidden:hidden,snap:snap)
                        try draft.add(point,ortho:snap == nil && ortho)
                        message = nil
                    } catch { message = error.localizedDescription }
                }
                .overlay(alignment:.topTrailing) {
                    Button("全图") { camera = Camera().fitted(drawing,hidden:hidden,size:proxy.size) }
                        .buttonStyle(.borderedProminent).padding(8)
                }
                .onAppear { camera = Camera().fitted(drawing,hidden:hidden,size:proxy.size) }
        }.clipped()
    }

    var body: some View {
        let preview = try? draft.result(layer:layer)
        VStack(spacing:6) {
            controls
            canvas(preview?.edges ?? draft.pendingEdges(layer:layer))
                .accessibilityElement(children:.contain)
                .accessibilityLabel("点选绘图区域")
                .accessibilityIdentifier("draft.canvas")
            if let p = draft.reference {
                Text(String(format:"X %.6g   Y %.6g   Z 0",p.x,p.y)).font(.caption.monospacedDigit())
            }
            Text(message ?? (preview == nil && draft.full ? "图形无效，请撤回重选。" : prompt))
                .font(.caption).accessibilityIdentifier("draft.prompt")
            HStack {
                Button(draft.closed ? "取消闭合" : "撤回") {
                    draft.undoPoint()
                    message = nil
                }.disabled(draft.points.isEmpty)
                TextField("x,y 或 @距离<角度",text:$input)
                    .textFieldStyle(.roundedBorder).focused($entering).onSubmit(enterPoint)
                    .autocorrectionDisabled().disabled(draft.full)
                Button("加点",action:enterPoint).disabled(input.isEmpty || draft.full)
            }.padding(.horizontal)
        }
        .navigationTitle("绘图 · \(layer)").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.confirmationAction) {
                if let preview, drawing.editable(layer), input.isEmpty {
                    Button("完成") { commit(preview.edit) }
                        .accessibilityIdentifier("draft.done")
                }
            }
        }
    }
}
