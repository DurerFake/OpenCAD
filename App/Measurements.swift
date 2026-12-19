import SwiftUI

enum MeasureMode: String, CaseIterable {
    case off = "浏览", length = "距离", angle = "角度", area = "面积"
    var limit: Int { self == .length ? 2 : self == .angle ? 3 : Int.max }
}
struct Measurement {
    var mode = MeasureMode.off
    var vertices: [SIMD3<Double>] = []
    var hint: String?
    mutating func select(_ p: SIMD3<Double>) {
        hint = nil
        if vertices.count >= mode.limit { vertices.removeAll() }
        if vertices.last != p { vertices.append(p) }
    }
    var label: String {
        if let hint { return hint }
        let v = vertices.map { OCPoint(x:$0.x,y:$0.y,z:$0.z) }
        if mode == .length && v.count == 2 {
            return String(format:"%.5g 图纸单位",oc_distance(v[0],v[1]))
        }
        if mode == .angle && v.count == 3 {
            let a = oc_angle(v[0],v[1],v[2])
            return a.isFinite ? String(format:"%.4f°",a) : "角度无效"
        }
        if mode == .area && v.count >= 3 {
            return String(format:"XY 投影面积 %.6g 平方单位",oc_area(v,Int32(v.count)))
        }
        if mode == .angle { return "依次选取端点、角顶点、端点" }
        return mode == .area ? "按边界顺序点选顶点，自动闭合" : "点选两个端点，测量空间距离"
    }
}
extension Camera {
    func screen(_ v: SIMD3<Double>, in d: Drawing, size: CGSize) -> CGPoint {
        let p = (v-d.center)/d.extent
        let x = p.x*cos(yaw)-p.y*sin(yaw)
        let y = (p.x*sin(yaw)+p.y*cos(yaw))*cos(pitch)-p.z*sin(pitch)
        let scale = Double(min(size.width,size.height))*0.86*zoom
        return .init(x:size.width/2+offset.width+CGFloat(x*scale),
                     y:size.height/2+offset.height-CGFloat(y*scale))
    }
    func nearest(_ tap: CGPoint, in d: Drawing, size: CGSize, hidden: Set<String>) -> SIMD3<Double>? {
        var best: SIMD3<Double>?
        var distance: CGFloat = 24
        for line in d.lines where !hidden.contains(line.layer) {
            // A tessellated curve's interior vertices are not exact object snaps.
            guard ["LINE","LWPOLYLINE","3DFACE","_3DFACE","MESH","POLYLINE_3D","POLYLINE_2D","SOLID"].contains(line.kind) else { continue }
            for v in [line.a,line.b] {
                let p = screen(v,in:d,size:size)
                let delta = hypot(tap.x-p.x,tap.y-p.y)
                if delta < distance { distance = delta; best = v }
            }
        }
        return best
    }
}
struct Ruler: View {
    let camera: Camera
    let drawing: Drawing
    let value: Measurement
    var body: some View {
        Canvas { context,size in
            let points = value.vertices.map { camera.screen($0,in:drawing,size:size) }
            guard let first = points.first else { return }
            var path = Path()
            path.move(to:first)
            for point in points.dropFirst() { path.addLine(to:point) }
            if value.mode == .area && points.count >= 3 {
                path.closeSubpath()
                context.fill(path,with:.color(.yellow.opacity(0.16)))
            }
            context.stroke(path,with:.color(.yellow),lineWidth:2)
            for point in points {
                let dot = CGRect(x:point.x-5,y:point.y-5,width:10,height:10)
                context.fill(Path(ellipseIn:dot),with:.color(.yellow))
            }
        }.allowsHitTesting(false)
    }
}
