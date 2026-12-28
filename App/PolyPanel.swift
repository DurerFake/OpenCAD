import SwiftUI

struct PolyCanvas: View {
    let shape: Polyline
    @Binding var index: Int
    var audit: PathAudit? = nil

    var body: some View {
        GeometryReader { proxy in
            let geo = try? shape.geometry()
            let view = scene(geo?.edges ?? [])
            let camera = Camera()
            Canvas { context,size in
                var path = Path()
                for edge in view.lines {
                    path.move(to:camera.screen(edge.a,in:view,size:size))
                    path.addLine(to:camera.screen(edge.b,in:view,size:size))
                }
                context.stroke(path,with:.color(.mint),lineWidth:2)
                for f in geo?.ribbon ?? [] {
                    var triangle = Path()
                    triangle.move(to:camera.screen(f.a,in:view,size:size))
                    triangle.addLine(to:camera.screen(f.b,in:view,size:size))
                    triangle.addLine(to:camera.screen(f.c,in:view,size:size))
                    triangle.closeSubpath()
                    context.fill(triangle,with:.color(.mint.opacity(0.5)))
                }
                if let audit {
                    var highlight = Path()
                    for edge in audit.marks(in:shape) {
                        highlight.move(to:camera.screen(edge.a,in:view,size:size))
                        highlight.addLine(to:camera.screen(edge.b,in:view,size:size))
                    }
                    context.stroke(highlight,with:.color(.red),lineWidth:4)
                }
                for (i,v) in shape.vertices.enumerated() {
                    let p = camera.screen(.init(v.point.x,v.point.y,shape.z),in:view,size:size)
                    let r: CGFloat = i == index ? 6 : 3
                    context.fill(Path(ellipseIn:CGRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2)),
                                 with:.color(i == index ? .orange : .primary))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { tap in
                var best: CGFloat = 24
                for (i,v) in shape.vertices.enumerated() {
                    let p = camera.screen(.init(v.point.x,v.point.y,shape.z),in:view,size:proxy.size)
                    let distance = hypot(tap.x-p.x,tap.y-p.y)
                    if distance < best { index = i; best = distance }
                }
            }
        }.frame(height:180)
    }

    private func scene(_ edges: [Segment]) -> Drawing {
        let d = Drawing()
        d.lines = edges
        d.fit()
        return d
    }
}

struct PolyPanel: View {
    let source: Polyline
    let others: [UInt64:Polyline]
    let restriction: String?
    let commit: (PolyChange) -> Void
    @State private var shape: Polyline
    @State private var index = 0
    @State private var audit: PathAudit?
    @State private var input = ""
    @State private var error: String?
    @State private var length = LengthInput()
    @State private var merged = [UInt64]()
    @Environment(\.dismiss) private var dismiss

    init(source: Polyline, others: [UInt64:Polyline], restriction: String?, commit: @escaping (PolyChange) -> Void) {
        self.source = source
        self.others = others
        self.restriction = restriction
        self.commit = commit
        _shape = State(initialValue:source)
    }

    private func update(_ work: (inout Polyline) throws -> Int) {
        do {
            var draft = shape
            let next = try work(&draft)
            _ = try draft.geometry()
            index = min(max(0,next),draft.vertices.count-1)
            audit = nil
            shape = draft
            input = ""
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func finish(_ shapes: [Polyline]) {
        do {
            for s in shapes { _ = try s.geometry() }
            commit(PolyChange(remove:[source.id]+merged,add:shapes))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private var matches: [UInt64] {
        guard !shape.closed else { return [] }
        return others.values.filter { other in
            guard other.id != shape.id, !merged.contains(other.id), !other.closed,
                  other.layer == shape.layer, other.z == shape.z else { return false }
            let endpoints = [shape.vertices.first?.point,shape.vertices.last?.point]
            return endpoints.contains(other.vertices.first?.point) || endpoints.contains(other.vertices.last?.point)
        }.map { $0.id }.sorted()
    }

    private var lengthSection: some View {
        Section {
            DisclosureGroup("调整中心线长度") {
                LengthControls(input:$length,current:PolylineMeasures(shape)?.length ?? 0)
                Text("缩短可跨越多个顶点。延长沿端段直线或圆弧继续，保留端宽。调整会清除拟合前的节点记录。").font(.caption)
                if let change = try? LengthChange(length.command),
                   let result = try? change.revised(shape), let metrics = PolylineMeasures(result) {
                    LabeledContent("调整后总长",value:String(format:"%.9g",metrics.length))
                    LabeledContent("调整后顶点数",value:String(result.vertices.count))
                    Button("应用到路径预览") {
                        update { draft in
                            draft = result
                            return change.start ? 0 : result.vertices.count-1
                        }
                        length = LengthInput()
                    }.disabled(!input.isEmpty)
                } else if !length.number.isEmpty || !length.text.isEmpty {
                    Text(LengthChange.invalid.localizedDescription).foregroundStyle(.orange)
                }
            }
        }
    }

    private var vertexSection: some View {
        Section("点选顶点，橙色表示当前顶点") {
            PolyCanvas(shape:shape,index:$index,audit:audit)
            Button("检查中心线自交") { audit = PathAudit(shape) }
            if let audit {
                Text(audit.message).font(.caption)
                HStack {
                    ForEach(audit.indices,id:\.self) { i in
                        Button("定位第 \(i+1) 段起点") { index = i }
                    }
                }.buttonStyle(.borderless).disabled(!input.isEmpty)
            }
            if let metrics = PolylineMeasures(shape) {
                Text(String(format:"中心线长度 %.7g",metrics.length) +
                    (metrics.area.map { String(format:" · 闭合面积 %.7g",$0) } ?? ""))
                    .font(.caption.monospacedDigit())
            }
            Stepper("顶点 \(index+1) / \(shape.vertices.count)",value:$index,in:0...max(0,shape.vertices.count-1))
            if shape.vertices.indices.contains(index) {
                let v = shape.vertices[index]
                Text("X \(v.point.x)   Y \(v.point.y)\n凸度 \(v.bulge)   宽度 \(v.start) → \(v.end)")
                    .font(.caption.monospacedDigit())
                TextField("X,Y 或 X,Y,凸度,起宽,终宽",text:$input).keyboardType(.numbersAndPunctuation)
                Button("载入当前坐标和参数") {
                    input = [v.point.x,v.point.y,v.bulge,v.start,v.end].map { String($0) }.joined(separator:",")
                }
                HStack {
                    Button("修改顶点") { setVertex(insert:false) }
                    Spacer()
                    Button("在其后插入") { setVertex(insert:true) }
                }.buttonStyle(.borderless).disabled(input.isEmpty)
                Button("删除顶点",role:.destructive) {
                    update { $0.vertices.remove(at:index); return index }
                }.disabled(shape.vertices.count <= 2)
                Button("等分下一段") {
                    update { try $0.bisect(index); return index+1 }
                }.disabled(index >= shape.edgeCount)
            }
        }
    }

    private func setVertex(insert: Bool) {
        update { draft in
            let values = input.split(separator:",",omittingEmptySubsequences:false).map {
                Double($0.trimmingCharacters(in:.whitespaces)) ?? .nan
            }
            guard [2,3,5].contains(values.count) else { throw Polyline.invalid }
            var vertex = insert ? PolyVertex(point:.zero) : draft.vertices[index]
            vertex.point = SIMD2(values[0],values[1])
            if values.count >= 3 { vertex.bulge = values[2] }
            if values.count == 5 { vertex.start = values[3]; vertex.end = values[4] }
            if insert { draft.vertices.insert(vertex,at:index+1); return index+1 }
            draft.vertices[index] = vertex
            return index
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                vertexSection
                if !shape.closed { lengthSection }
                if let error { Text(error).foregroundStyle(.orange) }
                Section("路径") {
                    if shape != source || !merged.isEmpty {
                        Text("拟合或添加偏移副本时会一并保存当前路径的修改。").font(.footnote)
                    }
                    if let restriction { Text(restriction).font(.footnote).foregroundStyle(.secondary) }
                    NavigationLink("圆角与倒角") {
                        PolyCornerPanel(source:shape,commit:{ result in
                            update { draft in
                                draft = result
                                return index
                            }
                        },index:index)
                    }.disabled(!input.isEmpty)
                    NavigationLink("按距离断开或去除区间") {
                        PolylineBreakPanel(source:shape) { paths in finish(paths) }
                    }.disabled(!input.isEmpty || restriction != nil)
                    NavigationLink("曲线拟合与恢复") {
                        PolylineFitPanel(source:shape) { fitted,copy in
                            if copy {
                                var path = fitted
                                path.id = Polyline.newID
                                if shape == source && merged.isEmpty {
                                    commit(PolyChange(remove:[],add:[path]))
                                    dismiss()
                                } else { finish([shape,path]) }
                            } else { finish([fitted]) }
                        }
                    }.disabled(!input.isEmpty)
                    NavigationLink("偏移副本") {
                        PolylineOffsetPanel(source:shape) { copy in
                            if shape == source && merged.isEmpty {
                                commit(PolyChange(remove:[],add:[copy]))
                                dismiss()
                            } else { finish([shape,copy]) }
                        }
                    }.disabled(!input.isEmpty)
                    Button(shape.closed ? "打开多段线" : "闭合多段线") {
                        update { $0.closed.toggle(); return index }
                    }
                    Button("反转方向") { update { $0.reverse(); return $0.vertices.count-1-index } }
                    Button("全部改为直线段") {
                        update { p in
                            for i in p.vertices.indices { p.vertices[i].bulge = 0 }
                            return index
                        }
                    }
                    ForEach(matches,id:\.self) { id in
                        Button("连接多段线 #\(id)") {
                            if let other = others[id] {
                                update { draft in
                                    draft = try draft.joined(with:other)
                                    return 0
                                }
                                if error == nil { merged.append(id) }
                            }
                        }
                    }
                    Button("在所选顶点断开并保存") {
                        do { finish(try shape.broken(at:index)) }
                        catch { self.error = error.localizedDescription }
                    }.disabled(!input.isEmpty || restriction != nil || (!shape.closed && (index == 0 || index == shape.vertices.count-1)))
                }
                Text("凸度为 0 时为直线，1 或 −1 为两个方向的半圆。线宽应用于当前顶点的出段。修改自动保存到本地项目，导出副本时会核对顶点和圆弧。").font(.footnote)
            }
            .navigationTitle("编辑多段线").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("保存") { finish([shape]) }.disabled(!input.isEmpty || (shape == source && merged.isEmpty))
                }
            }
            .onChange(of:index) { _ in input = "" }
        }
    }
}
