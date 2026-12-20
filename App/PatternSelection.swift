import SwiftUI

extension Drawing {
    func arraySource(_ line: Segment,primary: Segment,hidden: Set<String>) -> Bool {
        guard supportsArray(line), line.a != line.b,
              line.a.z == primary.a.z, line.b.z == primary.a.z,
              visible(line.layer,block:nil,hidden:hidden), editable(line.layer),
              owners[line.id] == nil else { return false }
        return arrayRoots[line.id] == nil || arrayRoots[line.id] == primary.id
    }
    func arrayEdges(_ group: [Segment]) -> [Segment] {
        let ids = Set(group.map { $0.id })
        if group.allSatisfy({ $0.kind == "LINE" }) { return group }
        return lines.filter { ids.contains(arrayID($0)) }
    }
}

extension Camera {
    // Only wholly enclosed objects enter the selection, in display order.
    func sources(in rect: CGRect,drawing: Drawing,primary: Segment,hidden: Set<String>,size: CGSize) -> [Segment] {
        let center = CGPoint(x:rect.midX,y:rect.midY)
        let window = pickWindow(center,in:drawing,size:size,reach:Double(max(rect.width,rect.height)/2))
        var selected = [Segment]()
        var seen = Set<UInt64>()
        var partial = Set<UInt64>()
        for i in PickIndex.query(drawing.lineIndex,window,count:drawing.lines.count) {
            let edge = drawing.lines[i]
            guard drawing.visible(edge.layer,block:edge.block,hidden:hidden) else { continue }
            let line = drawing.arrayObject(edge)
            guard drawing.arraySource(line,primary:primary,hidden:hidden),
                  rect.contains(screen(edge.a,in:drawing,size:size)),
                  rect.contains(screen(edge.b,in:drawing,size:size)) else { continue }
            if seen.insert(line.id).inserted {
                selected.append(line)
                if line.kind != "LINE" { partial.insert(line.id) }
            }
        }
        // Other chords may lie outside the spatial query entirely.
        if !partial.isEmpty {
            var outside = Set<UInt64>()
            for line in drawing.lines {
                let id = drawing.arrayID(line)
                guard partial.contains(id), !outside.contains(id) else { continue }
                if !rect.contains(screen(line.a,in:drawing,size:size)) ||
                   !rect.contains(screen(line.b,in:drawing,size:size)) { outside.insert(id) }
            }
            selected.removeAll { outside.contains($0.id) }
        }
        return selected
    }
}

struct PatternSelection: View {
    let drawing: Drawing
    let hidden: Set<String>
    let primary: Segment
    @State var camera: Camera
    @State var group: [Segment]
    let confirm: ([Segment]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var preview = [Segment]()
    @State private var boxing = false
    @State private var message: String?
    @GestureState private var drag: DragGesture.Value? = nil
    @GestureState private var scale: CGFloat = 1

    private func frame(_ value: DragGesture.Value) -> CGRect {
        CGRect(origin:value.startLocation,size:value.translation).standardized
    }
    private func adjusted(_ delta: CGSize,_ factor: CGFloat) -> Camera {
        var view = camera
        view.zoom = min(2000,max(0.02,camera.zoom*Double(factor)))
        let ratio = CGFloat(view.zoom/camera.zoom)
        view.offset.width = view.offset.width*ratio+delta.width
        view.offset.height = view.offset.height*ratio+delta.height
        return view
    }
    private func include(_ lines: [Segment]) {
        var ids = Set(group.map { $0.id })
        let extra = lines.filter { ids.insert($0.id).inserted }
        guard group.count+extra.count <= 10000 else { message = "源图元最多 10,000 个。"; return }
        group += extra
        message = extra.isEmpty ? "没有新增可用图元" : nil
    }
    var body: some View {
        NavigationStack {
            VStack {
                Picker("选择方式",selection:$boxing) {
                    Text("点选与平移").tag(false)
                    Text("框选添加").tag(true)
                }.pickerStyle(.segmented).padding(.horizontal)
                Text(message ?? (boxing ? "拖框添加完全包围的同高、未锁定图元" : "点选增减图元，橙色基准图元始终保留"))
                    .font(.caption)
                GeometryReader { proxy in
                    let view = boxing ? camera : adjusted(drag?.translation ?? .zero,scale)
                    Viewport(drawing:drawing,hidden:hidden,camera:view)
                        .overlay {
                            Canvas { context,size in
                                for line in preview {
                                    var path = Path()
                                    path.move(to:view.screen(line.a,in:drawing,size:size))
                                    path.addLine(to:view.screen(line.b,in:drawing,size:size))
                                    let color: Color = drawing.arrayID(line) == primary.id ? .orange : .mint
                                    context.stroke(path,with:.color(color),lineWidth:4)
                                }
                                if boxing, let drag {
                                    let rect = Path(frame(drag))
                                    context.fill(rect,with:.color(.mint.opacity(0.15)))
                                    context.stroke(rect,with:.color(.mint),lineWidth:1)
                                }
                            }.allowsHitTesting(false)
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture().updating($drag) { value,state,_ in state = value }
                            .onEnded { value in
                                if boxing {
                                    include(camera.sources(in:frame(value),drawing:drawing,primary:primary,
                                                           hidden:hidden,size:proxy.size))
                                } else { camera = adjusted(value.translation,1) }
                            })
                        .simultaneousGesture(MagnificationGesture().updating($scale) { value,state,_ in state = value }
                            .onEnded { if !boxing { camera = adjusted(.zero,$0) } })
                        .onTapGesture { point in
                            guard !boxing else { return }
                            guard let line = camera.pickLine(point,in:drawing,size:proxy.size,hidden:hidden,mode:.array) else {
                                message = "请选择直线、圆、圆弧、多段线或图块"; return
                            }
                            if line.id == primary.id { message = "基准图元决定阵列起点"; return }
                            if let i = group.firstIndex(where:{ $0.id == line.id }) {
                                group.remove(at:i)
                                message = nil
                            } else if drawing.arraySource(line,primary:primary,hidden:hidden) {
                                include([line])
                            } else { message = "请选择同高、未锁定且不属于其他阵列的图元" }
                        }
                        .overlay(alignment:.bottomTrailing) {
                            Button("全图") { camera = Camera().fitted(drawing,hidden:hidden,size:proxy.size) }
                                .buttonStyle(.borderedProminent).padding()
                        }
                }
                Button("仅保留基准图元") { group = [primary]; message = nil }.padding(.bottom,8)
            }
            .onAppear { preview = drawing.arrayEdges(group) }
            .onChange(of:group.map { $0.id }) { _ in preview = drawing.arrayEdges(group) }
            .navigationTitle("已选 \(group.count) 个").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("完成") { confirm(group); dismiss() } }
            }
        }
    }
}
