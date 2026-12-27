import SwiftUI
import simd

struct SurfaceHit {
    let index: Int
    let point: SIMD3<Double>
    let depth: Double
}

extension Camera {
    // Orthographic projection preserves barycentric coordinates. Compare
    // interpolated depth at the tap, never mean triangle depth.
    func surfaceHit(_ tap: CGPoint,in d: Drawing,size: CGSize,hidden: Set<String>) -> SurfaceHit? {
        guard size.width > 0, size.height > 0, d.extent > 0 else { return nil }
        let window = pickWindow(tap,in:d,size:size,reach:0.5)
        let cp = cos(pitch), sp = sin(pitch)
        let normal = SIMD3(sin(yaw)*sp,cos(yaw)*sp,cp)
        let right = SIMD3(cos(yaw),-sin(yaw),0.0)
        let up = SIMD3(sin(yaw)*cp,cos(yaw)*cp,-sp)
        let scale = Double(min(size.width,size.height))*0.86*zoom/d.extent
        guard scale > 0, scale.isFinite else { return nil }
        let x = Double(tap.x-size.width/2-offset.width)/scale
        let y = Double(size.height/2+offset.height-tap.y)/scale
        var best: SurfaceHit?
        for i in PickIndex.query(d.faceIndex,window,count:d.faces.count) {
            let f = d.faces[i]
            guard d.visible(f.layer,block:f.block,hidden:hidden) else { continue }
            let a = f.a-d.center, u = f.b-f.a, v = f.c-f.a
            let ux = simd_dot(u,right), uy = simd_dot(u,up)
            let vx = simd_dot(v,right), vy = simd_dot(v,up)
            let det = ux*vy-uy*vx
            let span = max(abs(ux),abs(uy),abs(vx),abs(vy))
            guard det.isFinite, abs(det) > 1e-12*span*span else { continue }
            let dx = x-simd_dot(a,right), dy = y-simd_dot(a,up)
            let s = (dx*vy-dy*vx)/det, t = (ux*dy-uy*dx)/det
            guard s >= -1e-10, t >= -1e-10, s+t <= 1+1e-10 else { continue }
            let delta = u*s+v*t
            let z = simd_dot(a+delta,normal)
            guard z.isFinite else { continue }
            if let best, z < best.depth || (z == best.depth && i < best.index) { continue }
            best = SurfaceHit(index:i,point:f.a+delta,depth:z)
        }
        return best
    }
}

struct SurfaceSelection {
    typealias Point = SIMD3<Double>
    struct Edge: Hashable {
        let a,b: Point
        init(_ u: Point,_ v: Point) {
            let forward = u.x != v.x ? u.x < v.x : (u.y != v.y ? u.y < v.y : u.z < v.z)
            a = forward ? u : v
            b = forward ? v : u
        }
    }
    struct Plane {
        let origin, normal: Point
    }
    struct Polygon {
        let range: Range<Int>
        let area: Double
        let projected: Double
        let edges: [Edge]
        let plane: Plane?

        init?(_ index: Int,in drawing: Drawing) {
            let faces = drawing.faces
            guard faces.indices.contains(index) else { return nil }
            let face = faces[index]
            let start = index-Int(face.triangleIndex), n = Int(face.triangleCount)
            guard start >= 0, face.triangleIndex < face.triangleCount, n <= 2046, start+n <= faces.count else { return nil }
            range = start..<(start+n)
            var counts = [Edge:Int]()
            var total = 0.0, xy = 0.0, flat = true
            var normal = Point.zero
            let origin = faces[start].a
            for i in range {
                let f = faces[i]
                guard f.triangleIndex == UInt16(i-start), f.triangleCount == face.triangleCount,
                      f.layer == face.layer, f.block == face.block else { return nil }
                let vector = simd_cross(f.b-f.a,f.c-f.a)
                let length = simd_length(vector)
                guard length > 0, length.isFinite else { return nil }
                if i == start { normal = vector/length }
                if simd_length(simd_cross(normal,vector/length)) > 1e-9 { flat = false }
                total += length/2
                xy += abs(vector.z)/2
                for edge in [Edge(f.a,f.b),Edge(f.b,f.c),Edge(f.c,f.a)] {
                    counts[edge,default:0] += 1
                }
            }
            let outline = counts.compactMap { $0.value == 1 ? $0.key : nil }
            guard total.isFinite, total > 0, outline.count == n+2,
                  counts.values.allSatisfy({ $0 <= 2 }) else { return nil }
            area = total
            projected = xy
            edges = outline
            plane = flat ? Plane(origin:origin,normal:normal) : nil
        }
    }

    private(set) var polygons = [Int:Polygon]()
    private(set) var area = 0.0
    private(set) var projected = 0.0
    private(set) var perimeter: Double?
    private(set) var boundary = [Edge]()
    private(set) var angle: Double?
    private(set) var separation: Double?
    private(set) var volume: Double?

    mutating func toggle(_ hit: SurfaceHit,in d: Drawing) -> String? {
        guard let polygon = Polygon(hit.index,in:d) else { return "面片不完整或退化，无法测量" }
        if polygons.removeValue(forKey:polygon.range.lowerBound) == nil {
            guard polygons.values.reduce(0,{ $0+$1.range.count })+polygon.range.count <= 20000 else {
                return "选中面超过 20,000 个三角片，请分批测量"
            }
            polygons[polygon.range.lowerBound] = polygon
        }
        summarize()
        return nil
    }

    // Select one edge-connected component. Ignore triangulation diagonals,
    // hidden layers and separate block instances, even if they touch.
    mutating func connected(_ hit: SurfaceHit,in d: Drawing,hidden: Set<String>) -> String? {
        guard let seed = Polygon(hit.index,in:d) else { return "面片不完整或退化，无法测量" }
        let start = seed.range.lowerBound
        if polygons[start] != nil { self = SurfaceSelection(); return nil }
        let block = d.faces[start].block
        var owner = [Edge:Int]()
        var parent = [Int:Int]()
        func root(_ i: Int) -> Int {
            var k = i
            while let next = parent[k], next != k {
                let grand = parent[next] ?? next
                parent[k] = grand
                k = grand
            }
            return k
        }
        var visited = 0, through = 0
        for (i,f) in d.faces.enumerated() where f.block == block && i >= through {
            guard d.visible(f.layer,block:f.block,hidden:hidden) else { continue }
            guard f.triangleIndex == 0 else { return "网格面片序号不完整，请改用选面" }
            visited += Int(f.triangleCount)
            guard visited <= 60000 else { return "可见面超过 60,000 个三角片，请隐藏部分图层或改用选面" }
            guard let p = Polygon(i,in:d) else { return "可见网格含退化或残缺面，请隐藏相应图层或改用选面" }
            through = p.range.upperBound
            parent[i] = i
            for edge in p.edges {
                if let other = owner[edge] {
                    let a = root(i), b = root(other)
                    if a != b { parent[max(a,b)] = min(a,b) }
                } else { owner[edge] = i }
            }
        }
        guard parent[start] != nil else { return "请点选可见面" }
        let group = root(start)
        var next = SurfaceSelection()
        var points = [OCPoint]()
        for i in parent.keys.sorted() where root(i) == group {
            guard let polygon = Polygon(i,in:d), points.count/3+polygon.range.count <= 20000 else {
                return "连片超过 20,000 个三角片，请改用选面"
            }
            next.polygons[i] = polygon
            for j in polygon.range {
                let f = d.faces[j]
                points.append(f.a.nativePoint)
                points.append(f.b.nativePoint)
                points.append(f.c.nativePoint)
            }
        }
        next.summarize()
        if next.perimeter == 0 && next.boundary.isEmpty {
            let result = points.withUnsafeBufferPointer { oc_shell_volume($0.baseAddress,$0.count/3) }
            if result > 0 && result.isFinite { next.volume = result }
        }
        self = next
        return nil
    }

    private mutating func summarize() {
        var counts = [Edge:Int]()
        volume = nil
        area = 0
        projected = 0
        angle = nil
        separation = nil
        for key in polygons.keys.sorted() {
            guard let p = polygons[key] else { continue }
            area += p.area
            projected += p.projected
            for edge in p.edges { counts[edge,default:0] += 1 }
        }
        boundary = counts.compactMap { $0.value == 1 ? $0.key : nil }
        perimeter = counts.values.contains(where:{ $0 > 2 }) ? nil :
            boundary.reduce(0.0) { $0+simd_length($1.b-$1.a) }
        let planes = polygons.values.compactMap { $0.plane }
        if polygons.count == 2, planes.count == 2 {
            let a = planes[0], b = planes[1]
            let sine = simd_length(simd_cross(a.normal,b.normal))
            if sine <= 1e-10 {
                separation = abs(simd_dot(a.origin-b.origin,a.normal))
                angle = 0
            } else {
                angle = atan2(sine,abs(simd_dot(a.normal,b.normal)))*180 / .pi
            }
        }
    }

    var connectedLabel: String {
        guard !polygons.isEmpty else { return "点选相连网格，测面积和边界。闭合网格可测体积。" }
        let summary = String(format:"%d 面 · 面积 %.7g",Int32(polygons.count),area)
        if let volume { return summary + String(format:"\n闭合体积 %.7g 立方单位",volume) }
        guard let perimeter else { return summary + "\n共边异常，无法确认体积" }
        if !boundary.isEmpty { return summary + String(format:"\n开口边界长 %.7g · 不计算体积",perimeter) }
        return summary + "\n未通过闭合网格校验，无法确认体积"
    }

    var label: String {
        guard !polygons.isEmpty else { return "点选最前方的面，再点取消。可多选，选两个平面可量夹角。" }
        let prefix = polygons.values.contains { $0.plane == nil } ? "分片面积" : "面积"
        var text = "\(polygons.count) 面 · \(prefix) " + String(format:"%.7g 平方单位",area)
        if let perimeter { text += String(format:" · 边界长 %.7g",perimeter) }
        if let separation { text += String(format:"\n平行面间距 %.7g",separation) }
        else if let angle { text += String(format:"\n平面夹角 %.5g°",angle) }
        else if polygons.count == 1 { text += String(format:"\nXY 投影分片和 %.7g",projected) }
        return text
    }
}
