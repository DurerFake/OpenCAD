import SwiftUI

struct SplineHandles: View {
    typealias Point = SIMD3<Double>
    let curve: CADSpline
    let lines: [Segment]
    let selected: Int
    let change: (Int,Point) -> Void
    @GestureState private var drag: DragGesture.Value?

    // Fit the original polygon once per edit. A moving handle must not
    // rescale the drawing until the user releases it.
    private struct Plot {
        let center: SIMD2<Double>
        let size: CGSize
        let scale: Double

        init(_ points: [Point],_ size: CGSize) {
            var lo = SIMD2(points[0].x,points[0].y), hi = lo
            for p in points {
                lo.x = min(lo.x,p.x)
                lo.y = min(lo.y,p.y)
                hi.x = max(hi.x,p.x)
                hi.y = max(hi.y,p.y)
            }
            center = lo+(hi-lo)/2
            self.size = size
            scale = min(max(1,Double(size.width)-48)/max(hi.x-lo.x,1e-12),
                        max(1,Double(size.height)-48)/max(hi.y-lo.y,1e-12))
        }
        func screen(_ p: Point) -> CGPoint {
            CGPoint(x:size.width/2+(p.x-center.x)*scale,y:size.height/2-(p.y-center.y)*scale)
        }
        func hit(_ gesture: DragGesture.Value,_ points: [Point],_ selected: Int) -> (Int,Point)? {
            var reach = 22.0
            var index: Int?
            for (i,p) in points.enumerated() {
                let q = screen(p)
                let distance = hypot(q.x-gesture.startLocation.x,q.y-gesture.startLocation.y)
                if distance < reach || (distance == reach && i == selected) {
                    index = i
                    reach = distance
                }
            }
            guard let i = index else { return nil }
            let t = gesture.translation
            let delta = Point(Double(t.width)/scale,-Double(t.height)/scale,0)
            return (i,points[i]+delta)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let plot = Plot(curve.controls,proxy.size)
            Canvas { context,_ in
                var draft = curve
                var active = selected
                var edges = lines
                if let drag, let (i,p) = plot.hit(drag,curve.controls,selected) {
                    active = i
                    draft.controls[i] = p
                    draft.synchronizeSeam()
                    edges = (try? draft.geometry()) ?? []
                }
                var polygon = Path()
                polygon.addLines(draft.controls.map { plot.screen($0) })
                context.stroke(polygon,with:.color(.orange),style:StrokeStyle(lineWidth:1,dash:[4,3]))
                var path = Path()
                if let first = edges.first { path.move(to:plot.screen(first.a)) }
                for edge in edges { path.addLine(to:plot.screen(edge.b)) }
                context.stroke(path,with:.color(.mint),lineWidth:2.5)
                for (i,p) in draft.controls.prefix(draft.uniqueCount).enumerated() {
                    let q = plot.screen(p)
                    let r: CGFloat = i == active ? 7 : 4
                    let dot = Path(ellipseIn:CGRect(x:q.x-r,y:q.y-r,width:r*2,height:r*2))
                    context.fill(dot,with:.color(i == active ? .white : .orange))
                }
            }
            .background(Color(white:0.10)).clipShape(RoundedRectangle(cornerRadius:12))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0)
                .updating($drag) { value,state,_ in state = value }
                .onEnded { value in
                    if let (i,p) = plot.hit(value,curve.controls,selected) { change(i,p) }
                })
        }
    }
}
