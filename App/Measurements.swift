import SwiftUI

enum MeasureMode: String, CaseIterable {
    case off = "浏览", length = "距离", angle = "角度", area = "面积", curve = "曲线", surface = "选面", component = "连片"
    var usesFaces: Bool { self == .surface || self == .component }
    var limit: Int { self == .length ? 2 : self == .angle ? 3 : Int.max }
}
struct Measurement {
    var mode = MeasureMode.off
    var vertices: [SIMD3<Double>] = []
    var hint: String?
    var snap = SnapKind.endpoint
    var curve: CircularFeature?
    var surface = SurfaceSelection()
    var target = DistanceTarget.point
    var clearance: Clearance?
    var pair = SpatialPair()
    var curved = CurveClearance()

    mutating func choose(_ target: DistanceTarget) {
        if self.target == target { return }
        if self.target.isPair || target.isPair { vertices = [] }
        pair = SpatialPair()
        curved = CurveClearance()
        self.target = target
        hint = nil
        clearance = nil
        if vertices.count > 1 { vertices.removeLast() }
    }

    private mutating func complete(_ tap: CGPoint,from p: SIMD3<Double>,camera: Camera,
                                   drawing: Drawing,size: CGSize,hidden: Set<String>) {
        switch target {
        case .point,.curves,.edgeCurve,.pointCurve,.edges,.edgeFace,.faces: return
        case .edge:
            guard let edge = camera.distanceEdge(tap,in:drawing,size:size,hidden:hidden) else {
                hint = "未点中可见直边，请放大或旋转后重试"
                return
            }
            clearance = Clearance(from:p,edge:edge)
        case .face:
            guard let hit = camera.surfaceHit(tap,in:drawing,size:size,hidden:hidden),
                  let result = Clearance(from:p,hit:hit,in:drawing) else {
                hint = "未点中有效面，请在面内点选"
                return
            }
            clearance = result
        }
        hint = nil
        if let clearance { vertices.append(clearance.end) }
    }
    mutating func tap(_ point: CGPoint,camera: Camera,drawing: Drawing,size: CGSize,hidden: Set<String>) {
        if mode == .length && target.needsCurve && (target.isPair || vertices.count == 1) {
            do {
                try curved.pick(point,target:target,point:target.isPair ? nil : vertices.first,
                                camera:camera,drawing:drawing,size:size,hidden:hidden)
                vertices = curved.reading.map { [$0.pair.a,$0.pair.b] } ?? []
                hint = nil
            } catch { hint = error.localizedDescription }
            return
        }
        if mode == .length && target.isPair {
            do {
                try pair.pick(point,target:target,camera:camera,drawing:drawing,size:size,hidden:hidden)
                hint = nil
                vertices = pair.result.map { [$0.a,$0.b] } ?? []
            } catch { hint = error.localizedDescription }
            return
        }
        if mode == .length, target != .point, vertices.count == 1, let p = vertices.first {
            complete(point,from:p,camera:camera,drawing:drawing,size:size,hidden:hidden)
            return
        }
        if mode.usesFaces {
            guard let hit = camera.surfaceHit(point,in:drawing,size:size,hidden:hidden) else {
                hint = "未点中面，请点选面内或旋转视图"
                return
            }
            if mode == .component { hint = surface.connected(hit,in:drawing,hidden:hidden) }
            else { hint = surface.toggle(hit,in:drawing) }
        } else if mode == .curve {
            curve = camera.curve(at:point,in:drawing,size:size,hidden:hidden)
            hint = curve == nil ? "请点选可见的圆、圆弧、椭圆或多段线弧段" : nil
        } else if let p = camera.nearest(point,in:drawing,size:size,hidden:hidden,snap:snap) {
            select(p)
        } else if snap == .intersection { hint = "未捕捉到同高交点，请放大后重试" }
        else { hint = "附近没有可捕捉的" + snap.rawValue }
    }
    mutating func select(_ p: SIMD3<Double>) {
        hint = nil
        if vertices.count >= mode.limit { vertices.removeAll(); clearance = nil; curved = CurveClearance() }
        if vertices.last != p { vertices.append(p) }
    }
    var label: String {
        if let hint { return hint }
        if mode == .length && target.needsCurve {
            if let reading = curved.reading { return reading.label }
            if target == .pointCurve { return vertices.isEmpty ? "先捕捉测量起点" : "再点选目标曲线" }
            if curved.first != nil { return "再点选目标曲线" }
            return target == .curves ? "选择第一条曲线" : "选择直线段或网格边"
        }
        if mode == .length && target.isPair {
            if let result = pair.result { return result.label }
            if pair.first == nil { return target == .faces ? "选择第一个面" : "选择第一条直边" }
            return target == .edges ? "选择第二条直边" : "选择目标面内部"
        }
        if mode == .component { return surface.connectedLabel }
        if mode == .surface { return surface.label }
        if mode == .curve { return curve?.label ?? "点选圆、椭圆或弧线，尺寸使用图纸单位" }
        let v = vertices.map { OCPoint(x:$0.x,y:$0.y,z:$0.z) }
        if mode == .length && target != .point && v.count < 2 {
            if v.isEmpty { return "先捕捉测量起点" }
            return target == .edge ? "再点选直线段或网格边" : "再点选目标面内部"
        }
        if mode == .length && v.count == 2 {
            let delta = vertices[1]-vertices[0]
            if let clearance {
                let finite = String(format:"最短距离 %.7g",oc_distance(v[0],v[1]))
                let plane = clearance.planeDistance.map { String(format:" · 到平面 %.7g",$0) } ?? ""
                return finite+plane+String(format:"\nΔX %.6g · ΔY %.6g · ΔZ %.6g",delta.x,delta.y,delta.z)
            }
            return String(format:"%.7g 图纸单位\nΔX %.6g · ΔY %.6g · ΔZ %.6g",
                          oc_distance(v[0],v[1]),delta.x,delta.y,delta.z)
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
        if mode == .angle { return "依次选取起点、角顶点、终点" }
        return mode == .area ? "按边界顺序点选顶点，自动闭合" : "点选两点，测量空间距离"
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
    func nearest(_ tap: CGPoint, in d: Drawing, size: CGSize, hidden: Set<String>,
                 snap: SnapKind = .endpoint) -> SIMD3<Double>? {
        if snap == .surface { return surfaceHit(tap,in:d,size:size,hidden:hidden)?.point }
        return measurementHit(tap,in:d,size:size,hidden:hidden,snap:snap)?.point
    }

    func curve(at tap: CGPoint,in d: Drawing,size: CGSize,hidden: Set<String>) -> CircularFeature? {
        measurementHit(tap,in:d,size:size,hidden:hidden,snap:nil)?.curve
    }

    func distanceCurve(at tap: CGPoint,in d: Drawing,size: CGSize,hidden: Set<String>) -> CurveClearance.Source? {
        guard let hit = measurementHit(tap,in:d,size:size,hidden:hidden,snap:nil,includeSplines:true) else {
            return nil
        }
        if let c = hit.curve { return .curve(c) }
        guard let i = hit.splineIndex, let s = d.measurementSpline(d.lines[i]) else { return nil }
        func belongs(_ j: Int) -> Bool {
            let line = d.lines[j]
            return line.block == d.lines[i].block && line.id == s.id && line.kind == d.lines[i].kind
        }
        var lo = i, hi = i+1
        while lo > 0 && belongs(lo-1) { lo -= 1 }
        while hi < d.lines.count && belongs(hi) { hi += 1 }
        return .spline(s,lo..<hi)
    }

    private func measurementHit(_ tap: CGPoint,in d: Drawing,size: CGSize,hidden: Set<String>,
                                snap: SnapKind?,includeSplines: Bool = false)
        -> (point:SIMD3<Double>,curve:CircularFeature?,splineIndex:Int?)? {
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
            let curve: CircularFeature?
            let splineIndex: Int?
        }
        var candidates = [Int:Candidate]()
        func add(_ v: Point,_ curve: CircularFeature? = nil,splineIndex: Int? = nil) {
            let q = project(v)
            let distance = q.x*q.x+q.y*q.y
            guard distance < 24*24, q.z.isFinite else { return }
            let key = Int((q.y*2).rounded())*100+Int((q.x*2).rounded())
            if let old = candidates[key], old.view.z > q.z ||
                (old.view.z == q.z && old.distance <= distance) { return }
            candidates[key] = Candidate(model:v,view:q,distance:distance,curve:curve,splineIndex:splineIndex)
        }
        var nearby = [SnapGeometry]()
        func closest(_ edge: Segment,within reach: Double = 24) -> Point? {
            let a = project(edge.a), b = project(edge.b)
            guard min(a.x,b.x) <= reach, max(a.x,b.x) >= -reach,
                  min(a.y,b.y) <= reach, max(a.y,b.y) >= -reach else { return nil }
            let delta = b-a
            let length = delta.x*delta.x+delta.y*delta.y
            let t = length < 1e-16 ? (b.z > a.z ? 1.0 : 0.0) :
                min(1,max(0,-(a.x*delta.x+a.y*delta.y)/length))
            let p = a+delta*t
            guard p.x*p.x+p.y*p.y < reach*reach else { return nil }
            return edge.a+(edge.b-edge.a)*t
        }
        let window = pickWindow(tap,in:d,size:size,reach:24)
        for index in PickIndex.query(d.curveIndex,window,count:d.curves.count) {
            let feature = d.curves[index]
            guard d.visible(feature.layer,block:feature.block,hidden:hidden) else { continue }
            switch snap {
            case .surface: return nil
            case .center: add(feature.center)
            case .quadrant: feature.quadrants { add($0) }
            case .midpoint:
                if !feature.closed {
                    if let ellipse = feature.ellipse {
                        let q = project(ellipse.center)
                        let reach = 24 + ellipse.major*scale/d.extent
                        if abs(q.x) < reach && abs(q.y) < reach { add(ellipse.midpoint) }
                    } else { add(feature.point(0.5)) }
                }
            case .endpoint:
                if !feature.closed && d.polylines[feature.id] == nil {
                    add(feature.point(0))
                    add(feature.point(1))
                }
            case .intersection:
                // Include the maximum chord error at high zoom. Final candidates
                // still have to lie within 24 screen points of the tap.
                let step = feature.sweep / Double(feature.range.count)
                let reach = 24 + feature.radius * scale/d.extent * step*step/8
                if feature.range.contains(where:{ closest(d.lines[$0],within:reach) != nil }) {
                    nearby.append(.curve(feature))
                }
            case nil:
                for i in feature.range {
                    if let p = closest(d.lines[i]) { add(p,feature) }
                }
            }
        }
        if includeSplines && (d.hasBlockSplines || !d.splines.isEmpty) {
            for index in PickIndex.query(d.lineIndex,window,count:d.lines.count) {
                let line = d.lines[index]
                guard d.measurementSpline(line) != nil,
                      d.visible(line.layer,block:line.block,hidden:hidden), let p = closest(line) else { continue }
                add(p,splineIndex:index)
            }
        }
        if snap == .intersection {
            let kinds: Set<String> = ["LINE","BLOCK_LINE","LWPOLYLINE","POLYLINE_2D"]
            for index in PickIndex.query(d.lineIndex,window,count:d.lines.count) {
                let line = d.lines[index]
                guard kinds.contains(line.kind), line.a.z == line.b.z,
                      d.visible(line.layer,block:line.block,hidden:hidden), closest(line) != nil else { continue }
                nearby.append(.segment(line.a,line.b))
            }
            // Bound the quadratic pair pass on very dense drawings.
            guard nearby.count <= 512 else { return nil }
            for i in nearby.indices {
                for j in 0..<i { nearby[i].intersections(with:nearby[j]) { add($0) } }
            }
        }
        if snap == .endpoint || snap == .midpoint {
            let kinds: Set<String> = ["LINE","BLOCK_LINE","LWPOLYLINE","3DFACE","_3DFACE","MESH","POLYLINE_MESH","POLYLINE_PFACE","POLYLINE_3D","POLYLINE_2D","SOLID"]
            func vertices(_ shape: Polyline,_ range: Range<Int>) {
                guard !hidden.contains(shape.layer) else { return }
                for i in range {
                    let v = shape.vertices[i]
                    if snap == .endpoint { add(Point(v.point.x,v.point.y,shape.z)) }
                    else if i < shape.edgeCount && abs(v.bulge) < 1e-12 {
                        let p = v.point*0.5 + shape.vertices[(i+1)%shape.vertices.count].point*0.5
                        add(Point(p.x,p.y,shape.z))
                    }
                }
            }
            if d.vertexIndex == nil {
                for shape in d.polylines.values { vertices(shape,shape.vertices.indices) }
            } else {
                for index in PickIndex.query(d.vertexIndex,window,count:d.vertexGroups.count) {
                    let group = d.vertexGroups[index]
                    if let shape = d.polylines[group.id] { vertices(shape,group.range) }
                }
            }
            for index in PickIndex.query(d.lineIndex,window,count:d.lines.count) {
                let line = d.lines[index]
                if snap == .endpoint, line.kind == "SPLINE" ||
                    (line.block != nil && d.measurementSpline(line)?.segmentKind == "SPLINE"),
                   d.visible(line.layer,block:line.block,hidden:hidden) {
                    func belongs(_ i: Int) -> Bool {
                        guard d.lines.indices.contains(i) else { return false }
                        let other = d.lines[i]
                        return other.id == line.id && other.block == line.block && other.kind == line.kind
                    }
                    if !belongs(index-1) { add(line.a) }
                    if !belongs(index+1) { add(line.b) }
                    continue
                }
                guard kinds.contains(line.kind), d.polylines[line.id] == nil,
                      d.visible(line.layer,block:line.block,hidden:hidden) else { continue }
                if snap == .endpoint { add(line.a); add(line.b) }
                else { add(line.a*0.5 + line.b*0.5) }
            }
        }
        var triangles = [(Point,Point,Point,Double)]()
        for index in PickIndex.query(d.faceIndex,window,count:d.faces.count) {
            let face = d.faces[index]
            guard d.visible(face.layer,block:face.block,hidden:hidden) else { continue }
            let a = project(face.a), b = project(face.b), c = project(face.c)
            guard min(a.x,b.x,c.x) <= 24, max(a.x,b.x,c.x) >= -24,
                  min(a.y,b.y,c.y) <= 24, max(a.y,b.y,c.y) >= -24 else { continue }
            if snap == .endpoint { add(face.a); add(face.b); add(face.c) }
            let u = b-a, v = c-a
            let det = u.x*v.y-u.y*v.x
            if !wireframe && abs(det) > 1e-12 { triangles.append((a,u,v,det)) }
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
            return (candidate.model,candidate.curve,candidate.splineIndex)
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
            if value.mode.usesFaces {
                func project(_ p: SIMD3<Double>) -> CGPoint { camera.screen(p,in:drawing,size:size) }
                var fill = Path(), border = Path()
                for polygon in value.surface.polygons.values {
                    for i in polygon.range where drawing.faces.indices.contains(i) {
                        let f = drawing.faces[i]
                        // Consistent screen winding avoids cancellation of
                        // opposing sides when highlighting a closed shell.
                        let a = project(f.a), b = project(f.b), c = project(f.c)
                        let forward = (b.x-a.x)*(c.y-a.y) >= (c.x-a.x)*(b.y-a.y)
                        fill.move(to:a)
                        fill.addLine(to:forward ? b : c)
                        fill.addLine(to:forward ? c : b)
                        fill.closeSubpath()
                    }
                }
                for edge in value.surface.boundary {
                    border.move(to:project(edge.a))
                    border.addLine(to:project(edge.b))
                }
                context.fill(fill,with:.color(.yellow.opacity(0.28)))
                context.stroke(border,with:.color(.yellow),lineWidth:2.5)
                return
            }
            if let curve = value.curve {
                func project(_ p: SIMD3<Double>) -> CGPoint { camera.screen(p,in:drawing,size:size) }
                var outline = Path()
                for i in curve.range where drawing.lines.indices.contains(i) {
                    let segment = drawing.lines[i]
                    outline.move(to:project(segment.a))
                    outline.addLine(to:project(segment.b))
                }
                context.stroke(outline,with:.color(.yellow),lineWidth:3)
                let center = project(curve.center)
                var radii = Path()
                radii.move(to:project(curve.point(0)))
                radii.addLine(to:center)
                radii.addLine(to:project(curve.point(curve.closed ? 0.5 : 1)))
                context.stroke(radii,with:.color(.yellow),style:StrokeStyle(lineWidth:1.5,dash:[5,3]))
                var marker = Path()
                marker.move(to:.init(x:center.x-7,y:center.y))
                marker.addLine(to:.init(x:center.x+7,y:center.y))
                marker.move(to:.init(x:center.x,y:center.y-7))
                marker.addLine(to:.init(x:center.x,y:center.y+7))
                context.stroke(marker,with:.color(.yellow),lineWidth:2)
                return
            }
            func highlight(_ edges: [SurfaceSelection.Edge],_ color: Color) {
                var outline = Path()
                for edge in edges {
                    outline.move(to:camera.screen(edge.a,in:drawing,size:size))
                    outline.addLine(to:camera.screen(edge.b,in:drawing,size:size))
                }
                context.stroke(outline,with:.color(color),lineWidth:3)
            }
            if let clearance = value.clearance { highlight(clearance.outline,.mint) }
            if let first = value.curved.first { highlight(first.outline(in:drawing),.mint) }
            if let second = value.curved.second { highlight(second.outline(in:drawing),.orange) }
            if let first = value.pair.first { highlight(first.outline,.mint) }
            if let second = value.pair.second { highlight(second.outline,.orange) }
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
