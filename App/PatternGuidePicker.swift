import SwiftUI

struct PatternGuidePicker: View {
    let drawing: Drawing
    let hidden: Set<String>
    let group: [Segment]
    @State var camera: Camera
    let confirm: (UInt64) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var lines = [Segment]()
    @State private var message: String?
    @GestureState private var drag = CGSize.zero
    @GestureState private var zoom: CGFloat = 1

    private func adjusted(_ delta: CGSize,_ factor: CGFloat) -> Camera {
        var view = camera
        view.zoom = min(2000,max(0.02,camera.zoom*Double(factor)))
        let ratio = CGFloat(view.zoom/camera.zoom)
        view.offset.width = view.offset.width*ratio+delta.width
        view.offset.height = view.offset.height*ratio+delta.height
        return view
    }

    private func select(_ p: CGPoint,size: CGSize) {
        lines = []
        guard let source = group.first,
              let line = camera.pickLine(p,in:drawing,size:size,hidden:hidden,mode:.arrayGuide),
              line.a.z == source.a.z, !group.contains(where:{ $0.id == line.id }) else {
            message = PatternRoute.invalid.localizedDescription
            return
        }
        var spec = LinePattern(mode:.path)
        spec.guideID = line.id
        do {
            let route = try PatternRoute(spec,drawing:drawing,source:source)
            lines = drawing.lines.filter { $0.block == nil && $0.id == line.id }
            let label = route.closed ? "闭合路径" : "开放路径"
            message = label + " · " + line.layer + String(format:" · 长度 %.9g",route.length)
        } catch { message = error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            VStack {
                Text(message ?? "点选同高的直线、圆、圆弧或轻量多段线。")
                    .font(.subheadline).padding(.horizontal)
                GeometryReader { proxy in
                    let view = adjusted(drag,zoom)
                    Viewport(drawing:drawing,hidden:hidden,camera:view)
                        .overlay {
                            Canvas { context,size in
                                var path = Path()
                                for line in lines {
                                    path.move(to:view.screen(line.a,in:drawing,size:size))
                                    path.addLine(to:view.screen(line.b,in:drawing,size:size))
                                }
                                context.stroke(path,with:.color(.mint),lineWidth:4)
                            }.allowsHitTesting(false)
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture().updating($drag) { value,state,_ in state = value.translation }
                            .onEnded { camera = adjusted($0.translation,1) })
                        .simultaneousGesture(MagnificationGesture().updating($zoom) { value,state,_ in state = value }
                            .onEnded { camera = adjusted(.zero,$0) })
                        .onTapGesture { p in select(p,size:proxy.size) }
                }
                Text("默认保持源组原位。可在阵列面板反向排列，或选择将源组移到路径起点。")
                    .font(.caption).padding()
            }
            .navigationTitle("选择阵列路径").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("使用路径") {
                        if let line = lines.first { confirm(line.id); dismiss() }
                    }.disabled(lines.isEmpty)
                }
            }
        }
    }
}
