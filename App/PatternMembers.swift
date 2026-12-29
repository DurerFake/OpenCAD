import SwiftUI

struct PatternMemberMap: Identifiable {
    let id = UUID()
    let spec: LinePattern
    let group: [Segment]
    let scene: Drawing
    let ranges: [Range<Int>]
    let sourceStart: Int

    init(spec: LinePattern,group: [Segment],drawing: Drawing) throws {
        var full = spec
        full.omitted = nil
        let result = try full.geometry(of:group,in:drawing)
        guard result.memberRanges.count == spec.ids.count else { throw GroupTransform.invalid }
        self.spec = spec
        self.group = group
        ranges = result.memberRanges
        sourceStart = result.lines.count
        let view = Drawing()
        view.lines = result.lines + drawing.arrayEdges(group)
        view.fit(buildIndices:false)
        scene = view
    }

    func hit(_ tap: CGPoint,size: CGSize,camera: Camera) -> Int? {
        var best = 22.0
        var index: Int?
        for i in ranges.indices {
            for j in ranges[i] {
                let line = scene.lines[j]
                let a = camera.screen(line.a,in:scene,size:size)
                let b = camera.screen(line.b,in:scene,size:size)
                let x = Double(b.x-a.x), y = Double(b.y-a.y)
                let u = Double(tap.x-a.x), v = Double(tap.y-a.y)
                let length = x*x+y*y
                let t = length > 0 ? min(1,max(0,(x*u+y*v)/length)) : 0
                let distance = hypot(u-x*t,v-y*t)
                if distance < best { best = distance; index = i }
            }
        }
        return index
    }
}

struct PatternMembers: View {
    let map: PatternMemberMap
    let confirm: (Set<PatternCell>?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var omitted: Set<PatternCell>
    @State private var index = 0
    @State private var camera = Camera()
    @GestureState private var drag = CGSize.zero
    @GestureState private var zoom: CGFloat = 1

    init(map: PatternMemberMap,confirm: @escaping (Set<PatternCell>?) -> Void) {
        self.map = map
        self.confirm = confirm
        _omitted = State(initialValue:map.spec.omitted ?? [])
    }

    private var spec: LinePattern { map.spec }
    private var selected: PatternCell { spec.cell(at:index) }
    private var slot: Int { index/spec.width }
    private var cells: Set<PatternCell> {
        let first = slot*spec.width
        return Set((first..<(first+spec.width)).map { spec.cell(at:$0) })
    }
    private var title: String {
        if spec.mode == .grid { return "第 \(selected.row+1) 行 · 第 \(selected.column+1) 列" }
        return "第 \(slot+2) 项（含源组）"
    }

    private func adjusted(_ translation: CGSize,_ scale: CGFloat) -> Camera {
        var result = camera
        result.zoom = min(2000,max(0.1,camera.zoom*Double(scale)))
        let ratio = CGFloat(result.zoom/camera.zoom)
        result.offset.width = camera.offset.width*ratio+translation.width
        result.offset.height = camera.offset.height*ratio+translation.height
        return result
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let view = adjusted(drag,zoom)
            Canvas { context,size in
                func draw(_ range: Range<Int>,_ color: Color,_ width: CGFloat) {
                    var path = Path()
                    for j in range {
                        let line = map.scene.lines[j]
                        path.move(to:view.screen(line.a,in:map.scene,size:size))
                        path.addLine(to:view.screen(line.b,in:map.scene,size:size))
                    }
                    context.stroke(path,with:.color(color),lineWidth:width)
                }
                draw(map.sourceStart..<map.scene.lines.count,.orange,2)
                for i in map.ranges.indices where i != index {
                    draw(map.ranges[i],omitted.contains(spec.cell(at:i)) ? .gray : .mint,1.5)
                }
                draw(map.ranges[index],omitted.contains(selected) ? .red : .yellow,3.5)
            }.background(Color.black).contentShape(Rectangle())
                .gesture(DragGesture().updating($drag) { value,state,_ in state = value.translation }
                    .onEnded { camera = adjusted($0.translation,1) })
                .simultaneousGesture(MagnificationGesture().updating($zoom) { value,state,_ in state = value }
                    .onEnded { camera = adjusted(.zero,$0) })
                .onTapGesture { p in
                    if let hit = map.hit(p,size:proxy.size,camera:view) { index = hit }
                }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing:10) {
                HStack {
                    Text("保留 \(spec.ids.count-omitted.count) · 跳过 \(omitted.count)")
                    Spacer()
                    Button("全图") { camera = Camera() }
                    Button("全部恢复") { omitted.removeAll() }.disabled(omitted.isEmpty)
                }.padding(.horizontal)
                canvas
                Text("点选副本，黄色为保留，红色为跳过。橙色源组不可移除。")
                    .font(.caption).padding(.horizontal)
                VStack {
                    Stepper(title,value:Binding(get:{ slot },set:{ index = $0*spec.width+index%spec.width }),
                            in:0...(map.ranges.count/spec.width-1))
                    if spec.width > 1 {
                        Picker("源对象",selection:$index) {
                            ForEach(0..<spec.width,id:\.self) { i in
                                let source = map.group[i]
                                Text("\(source.layer) #\(String(source.id,radix:16,uppercase:true))")
                                    .tag(slot*spec.width+i)
                            }
                        }
                    }
                    HStack {
                        Button(omitted.contains(selected) ? "恢复此对象" : "跳过此对象") {
                            if omitted.contains(selected) { omitted.remove(selected) }
                            else { omitted.insert(selected) }
                        }.buttonStyle(.borderedProminent)
                        if spec.width > 1 {
                            Button(cells.isSubset(of:omitted) ? "恢复此位置" : "跳过此位置") {
                                let position = cells
                                if position.isSubset(of:omitted) { omitted.subtract(position) }
                                else { omitted.formUnion(position) }
                            }.buttonStyle(.bordered)
                        }
                    }
                    if omitted.count == spec.ids.count { Text("请至少保留一个副本。").foregroundStyle(.orange) }
                }.padding(.horizontal)
            }
            .padding(.bottom,8)
            .navigationTitle("编辑阵列成员").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("应用") { confirm(omitted.isEmpty ? nil : omitted); dismiss() }
                        .disabled(omitted.count == spec.ids.count)
                }
            }
        }
    }
}
