import SwiftUI

extension Camera {
    // Markup is available only in the unrotated XY view.
    func model(_ point: CGPoint, in drawing: Drawing, size: CGSize) -> SIMD2<Double> {
        let scale = Double(min(size.width,size.height))*0.86*zoom/drawing.extent
        return .init(drawing.center.x + Double(point.x-size.width/2-offset.width)/scale,
                     drawing.center.y - Double(point.y-size.height/2-offset.height)/scale)
    }
}
struct Markup: View {
    let drawing: Drawing
    let camera: Camera
    let marks: [Mark]
    let tool: Mark.Tool?
    let commit: (Mark) -> Void
    @State private var stroke: [SIMD2<Double>] = []
    @State private var text = ""
    @State private var anchor: SIMD2<Double>?
    @State private var entering = false

    private func paint(_ mark: Mark, _ context: inout GraphicsContext, _ size: CGSize) {
        let pts = mark.points.map { camera.screen(.init($0.x,$0.y,0),in:drawing,size:size) }
        guard let a = pts.first, let b = pts.last else { return }
        var path = Path()
        path.move(to:a)
        switch mark.tool {
        case .ink: for point in pts.dropFirst() { path.addLine(to:point) }
        case .ellipse:
            path.addEllipse(in:CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(b.x-a.x),height:abs(b.y-a.y)))
        case .arrow:
            path.addLine(to:b)
            let t = atan2(b.y-a.y,b.x-a.x)
            for delta: CGFloat in [-0.45,0.45] {
                path.move(to:b)
                path.addLine(to:CGPoint(x:b.x-14*cos(t+delta),y:b.y-14*sin(t+delta)))
            }
        case .label:
            context.draw(Text(mark.text).foregroundColor(.orange).bold(),at:a,anchor:.bottomLeading)
            return
        }
        context.stroke(path,with:.color(.orange),style:StrokeStyle(lineWidth:2.5,lineCap:.round,lineJoin:.round))
    }
    var body: some View {
        GeometryReader { proxy in
            Canvas { context,size in
                for mark in marks { paint(mark,&context,size) }
                if let tool, !stroke.isEmpty {
                    paint(Mark(id:UUID(),tool:tool,points:stroke,text:""),&context,size)
                }
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { value in
                    guard let tool, tool != .label else { return }
                    let p = camera.model(value.location,in:drawing,size:proxy.size)
                    if stroke.isEmpty { stroke = [camera.model(value.startLocation,in:drawing,size:proxy.size)] }
                    if tool == .ink { stroke.append(p) } else { stroke = [stroke[0],p] }
                }.onEnded { value in
                    defer { stroke.removeAll() }
                    guard let tool else { return }
                    if tool == .label {
                        anchor = camera.model(value.location,in:drawing,size:proxy.size)
                        entering = true
                    } else if stroke.count > 1 {
                        commit(Mark(id:UUID(),tool:tool,points:stroke,text:""))
                    }
                })
        }
        .allowsHitTesting(tool != nil)
        .alert("添加本地备注",isPresented:$entering) {
            TextField("文字",text:$text)
            Button("取消",role:.cancel) { text = "" }
            Button("保存") {
                if let anchor, !text.isEmpty { commit(Mark(id:UUID(),tool:.label,points:[anchor],text:text)) }
                text = ""
            }
        }
    }
}
