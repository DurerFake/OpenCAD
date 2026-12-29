import SwiftUI

extension Camera {
    func alignmentPoint(_ location: CGPoint,in drawing: Drawing,size: CGSize,hidden: Set<String>,
                        elevation: Double,snap: SnapKind?) throws -> SIMD2<Double> {
        guard pitch == 0, yaw == 0, size.width > 0, size.height > 0 else {
            throw CADFailure(reason:"请在俯视图取点。")
        }
        guard let snap else { return model(location,in:drawing,size:size) }
        guard let p = nearest(location,in:drawing,size:size,hidden:hidden,snap:snap) else {
            throw CADFailure(reason:"未捕捉到可见的" + snap.rawValue)
        }
        guard p.z == elevation else { throw CADFailure(reason:"该点与所选图元标高不同。") }
        return SIMD2(p.x,p.y)
    }
}

struct AlignmentPicker: View {
    let drawing: Drawing
    let hidden: Set<String>
    let elevation: Double
    @State var camera: Camera
    @State var guide: AlignmentGuide
    let confirm: (AlignmentGuide) -> Void
    @State private var snap: SnapKind? = .endpoint
    @State private var message: String?
    @GestureState private var drag = CGSize.zero
    @GestureState private var scale: CGFloat = 1
    @Environment(\.dismiss) private var dismiss

    private func adjusted(_ delta: CGSize,_ factor: CGFloat) -> Camera {
        var view = camera
        view.zoom = min(2000,max(0.02,camera.zoom*Double(factor)))
        let ratio = CGFloat(view.zoom/camera.zoom)
        view.offset.width = view.offset.width*ratio+delta.width
        view.offset.height = view.offset.height*ratio+delta.height
        return view
    }

    private func overlay(_ view: Camera) -> some View {
        Canvas { context,size in
            let pts = guide.points.map { view.screen(.init($0.x,$0.y,elevation),in:drawing,size:size) }
            for i in pts.indices {
                let color: Color = i%2 == 0 ? .orange : .mint
                let p = pts[i]
                if i >= 2 {
                    var line = Path()
                    line.move(to:pts[i-2])
                    line.addLine(to:p)
                    context.stroke(line,with:.color(color),lineWidth:3)
                }
                if i%2 == 1 {
                    var arrow = Path()
                    arrow.move(to:pts[i-1])
                    arrow.addLine(to:p)
                    context.stroke(arrow,with:.color(.white),style:StrokeStyle(lineWidth:1,dash:[4,4]))
                }
                context.fill(Path(ellipseIn:CGRect(x:p.x-5,y:p.y-5,width:10,height:10)),with:.color(color))
                let name = (i%2 == 0 ? "源" : "目标") + String(i/2+1)
                let label = Text(name).font(.caption.bold()).foregroundColor(color)
                context.draw(label,at:CGPoint(x:p.x,y:p.y+(i%2 == 0 ? -16 : 16)))
            }
        }.allowsHitTesting(false)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing:8) {
                HStack {
                    Picker("捕捉",selection:$snap) {
                        Text("自由点").tag(nil as SnapKind?)
                        ForEach(SnapKind.allCases.filter { $0 != .surface },id:\.self) { kind in
                            Text(kind.rawValue).tag(Optional(kind))
                        }
                    }.onChange(of:snap) { _ in message = nil }
                    Spacer()
                    Button("撤回一点") { guide.points.removeLast(); message = nil }
                        .disabled(guide.points.isEmpty)
                    Button("重选") { guide.points = []; message = nil }.disabled(guide.points.isEmpty)
                }.padding(.horizontal)
                Text(message ?? guide.prompt).font(.subheadline)
                GeometryReader { proxy in
                    let view = adjusted(drag,scale)
                    Viewport(drawing:drawing,hidden:hidden,camera:view)
                        .overlay { overlay(view) }
                        .contentShape(Rectangle())
                        .gesture(DragGesture().updating($drag) { value,state,_ in state = value.translation }
                            .onEnded { camera = adjusted($0.translation,1) })
                        .simultaneousGesture(MagnificationGesture().updating($scale) { value,state,_ in state = value }
                            .onEnded { camera = adjusted(.zero,$0) })
                        .onTapGesture { p in
                            guard guide.points.count < 4 else { return }
                            do {
                                let hit = try camera.alignmentPoint(p,in:drawing,size:proxy.size,hidden:hidden,
                                                                    elevation:elevation,snap:snap)
                                if guide.points.count >= 2 && guide.points[guide.points.count-2] == hit {
                                    message = "同一方向的两个参考点不能重合"
                                    return
                                }
                                guide.points.append(hit)
                                message = nil
                            } catch { message = error.localizedDescription }
                        }
                        .onAppear {
                            if camera.pitch != 0 || camera.yaw != 0 {
                                camera = Camera().fitted(drawing,hidden:hidden,size:proxy.size)
                            }
                        }
                }
                if guide.points.count == 4 {
                    Toggle("按目标长度等比缩放",isOn:$guide.scale).padding(.horizontal)
                }
                Text("橙色为源点，薄荷色为目标点。可拖动平移、双指缩放。")
                    .font(.caption).padding(.bottom,8)
            }
            .navigationTitle("对齐参考点").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("预览") { confirm(guide); dismiss() }.disabled(!guide.complete)
                }
            }
        }
    }
}
