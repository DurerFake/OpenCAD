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
            let area = oc_planar_area(v,Int32(v.count))
            let xy = String(format:"XY 投影 %.6g 平方单位",oc_area(v,Int32(v.count)))
            return area.isFinite ? String(format:"平面面积 %.6g · ",area) + xy : "非共面或退化 · " + xy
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
        // Use the same view rotation and normalized depth bias as the Metal shader.
        let sy = sin(yaw), cy = cos(yaw), sp = sin(pitch), cp = cos(pitch)
        let scale = Double(min(size.width,size.height))*0.86*zoom
        let ox = Double(size.width/2+offset.width-tap.x)
        let oy = Double(size.height/2+offset.height-tap.y)
        typealias Point = SIMD3<Double>
        func project(_ v: Point) -> Point {
            let p = (v-d.center)/d.extent
            let y = p.x*sy+p.y*cy
            return Point(ox+(p.x*cy-p.y*sy)*scale,oy-(y*cp-p.z*sp)*scale,y*sp+p.z*cp)
        }
        // Limit work in dense meshes to the frontmost point in each half-point cell.
        struct Candidate {
            let model, view: Point
            let distance: Double
        }
        var candidates = [Int:Candidate]()
        func add(_ v: Point) {
            let q = project(v)
            let distance = q.x*q.x+q.y*q.y
            guard distance < 24*24, q.z.isFinite else { return }
            let key = Int((q.y*2).rounded())*100+Int((q.x*2).rounded())
            if let old = candidates[key], old.view.z > q.z ||
                (old.view.z == q.z && old.distance <= distance) { return }
            candidates[key] = Candidate(model:v,view:q,distance:distance)
        }
        let kinds: Set<String> = ["LINE","BLOCK_LINE","LWPOLYLINE","3DFACE","_3DFACE","MESH","POLYLINE_3D","POLYLINE_2D","SOLID"]
        for shape in d.polylines.values where !hidden.contains(shape.layer) {
            for v in shape.vertices { add(Point(v.point.x,v.point.y,shape.z)) }
        }
        for line in d.lines where d.visible(line.layer,block:line.block,hidden:hidden) {
            guard kinds.contains(line.kind) else { continue }
            add(line.a)
            add(line.b)
        }
        var triangles = [(Point,Point,Point,Double)]()
        for face in d.faces where d.visible(face.layer,block:face.block,hidden:hidden) {
            let a = project(face.a), b = project(face.b), c = project(face.c)
            guard min(a.x,b.x,c.x) <= 24, max(a.x,b.x,c.x) >= -24,
                  min(a.y,b.y,c.y) <= 24, max(a.y,b.y,c.y) >= -24 else { continue }
            add(face.a)
            add(face.b)
            add(face.c)
            let u = b-a, v = c-a
            let det = u.x*v.y-u.y*v.x
            if abs(det) > 1e-12 { triangles.append((a,u,v,det)) }
        }
        let ordered = candidates.values.sorted {
            $0.distance == $1.distance ? $0.view.z > $1.view.z : $0.distance < $1.distance
        }
        outer: for candidate in ordered {
            for (a,u,v,det) in triangles {
                let p = candidate.view-a
                let s = (p.x*v.y-p.y*v.x)/det
                let t = (u.x*p.y-u.y*p.x)/det
                if s >= 0 && t >= 0 && s+t <= 1 && s*u.z+t*v.z > p.z+0.0002 {
                    continue outer
                }
            }
            return candidate.model
        }
        return nil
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
