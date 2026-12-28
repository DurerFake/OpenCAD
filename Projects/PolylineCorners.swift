import Foundation
import simd

// Work relative to the corner. Offsetting the analytic supports gives the
// centers of circles tangent to both finite segments, including bulge arcs.
private struct CornerEdge {
    typealias XY = SIMD2<Double>
    let a,b: XY
    let sweep,length: Double
    let heading: Double
    let center: XY?
    let radius: Double

    init(_ v: PolyVertex,_ w: PolyVertex,origin: XY) {
        a = v.point-origin
        b = w.point-origin
        let d = b-a
        let chord = hypot(d.x,d.y)
        let k = abs(v.bulge) < 1e-12 ? 0 : v.bulge
        sweep = 4*atan(k)
        heading = atan2(d.y,d.x)-sweep/2
        if k != 0 {
            center = a+d*0.5+XY(-d.y,d.x)*((1/k-k)/4)
            radius = chord*(abs(k)+1/abs(k))/4
            length = radius*abs(sweep)
        } else {
            center = nil
            radius = 0
            length = chord
        }
    }

    func offset(_ left: Double) throws -> SnapGeometry {
        if let c = center {
            let r = radius-(sweep > 0 ? left : -left)
            guard r > 0, r.isFinite else { throw PolyCorner.noRoom }
            return .curve(CircularFeature(id:1,layer:"0",range:0..<0,center:.init(c.x,c.y,0),
                                          radius:r,start:heading-(sweep > 0 ? 1 : -1)*Double.pi/2,
                                          sweep:sweep,closed:false))
        }
        let shift = XY(-sin(heading),cos(heading))*left
        let p = a+shift, q = b+shift
        return .segment(.init(p.x,p.y,0),.init(q.x,q.y,0))
    }

    func fraction(_ p: XY) -> Double {
        if let c = center {
            let first = a-c, last = p-c
            let delta = atan2(first.x*last.y-first.y*last.x,simd_dot(first,last))
            return CADArc.normalized(sweep > 0 ? delta : -delta)/abs(sweep)
        }
        return simd_dot(p-a,(b-a)/length)/length
    }
}

struct PolyCorner {
    static var noRoom: CADFailure { CADFailure(reason:"无法保留有效线段，请减小半径或退距，检查折返与相邻切点。") }
    static var usage: CADFailure { CADFailure(reason:"请输入 FILLET 半径 顶点号 或 CHAMFER 前退距 后退距 顶点号。ALL 表示全部转角。") }
    let first: Double
    let second: Double?
    let index: Int?

    init(_ command: String) throws {
        let words = command.uppercased().split(whereSeparator:{ $0.isWhitespace })
        guard (words.count == 3 && words.first == "FILLET") || (words.count == 4 && words.first == "CHAMFER"),
              let a = Double(words[1]), a.isFinite, a > 0 else { throw Self.usage }
        first = a
        if words.count == 4 {
            guard let b = Double(words[2]), b.isFinite, b > 0 else { throw Self.usage }
            second = b
        } else { second = nil }
        if words.last == "ALL" { index = nil }
        else {
            guard let n = Int(words[words.count-1]), n > 0 else { throw Self.usage }
            index = n-1
        }
    }

    private struct Cut {
        let incoming,outgoing,bulge: Double
    }

    private func cut(_ before: CornerEdge,_ after: CornerEdge) throws -> Cut? {
        let angle = after.heading-before.heading-before.sweep
        let turn = atan2(sin(angle),cos(angle))
        guard abs(turn) > 1e-10 else { return nil }
        guard Double.pi-abs(turn) > 1e-10 else { throw Self.noRoom }
        if let second {
            return Cut(incoming:1-first/before.length,outgoing:second/after.length,bulge:0)
        }
        let left = turn > 0 ? first : -first
        let a = try before.offset(left), b = try after.offset(left)
        var best: Cut?
        var shortest = Double.infinity
        a.intersections(with:b) { point in
            let p = SIMD2(point.x,point.y)
            let t = before.fraction(p), u = after.fraction(p)
            guard t > 0, t < 1, u > 0, u < 1 else { return }
            let delta = angle+before.sweep*(1-t)+after.sweep*u
            let sweep = atan2(sin(delta),cos(delta))
            let trim = before.length*(1-t)+after.length*u
            guard sweep*turn > 0, trim < shortest else { return }
            shortest = trim
            best = Cut(incoming:t,outgoing:u,bulge:tan(sweep/4))
        }
        guard let best else { throw Self.noRoom }
        return best
    }

    func revised(_ source: Polyline) throws -> Polyline {
        let path = try candidate(source)
        let audit = PathAudit(path)
        guard audit == .simple else { throw CADFailure(reason:audit.message) }
        return path
    }

    func candidate(_ source: Polyline) throws -> Polyline {
        let v = source.vertices, n = v.count
        guard n >= 2, n <= 100000 else { throw Polyline.invalid }
        let range = source.closed ? 0..<n : 1..<(n-1)
        if let index, !range.contains(index) {
            throw CADFailure(reason:"请选择有效转角，开放路径的首尾点不能倒角。")
        }
        var cuts = [Int:Cut]()
        for i in range where index == nil || i == index {
            let a = CornerEdge(v[(i+n-1)%n],v[i],origin:v[i].point)
            let b = CornerEdge(v[i],v[(i+1)%n],origin:v[i].point)
            if let cut = try cut(a,b) { cuts[i] = cut }
        }
        guard !cuts.isEmpty else { throw CADFailure(reason:"所选位置已相切或共线，没有可处理的转角。") }
        guard n+cuts.count <= 100000 else { throw Polyline.invalid }
        var vertices = [PolyVertex]()
        func width(_ a: PolyVertex,_ t: Double) -> Double {
            if t == 1 { return a.end }
            return a.start+(a.end-a.start)*t
        }
        for i in v.indices {
            let next = (i+1)%n
            let low = cuts[i]?.outgoing ?? 0
            let high = cuts[next]?.incoming ?? 1
            guard low >= 0, high <= 1, high-low > 1e-10 else { throw Self.noRoom }
            if let cut = cuts[i] {
                let previous = v[(i+n-1)%n]
                vertices.append(PolyVertex(point:previous.position(to:v[i],fraction:cut.incoming),
                                           bulge:cut.bulge,start:width(previous,cut.incoming),end:width(v[i],low)))
            }
            if low == 0 && high == 1 { vertices.append(v[i]); continue }
            vertices.append(PolyVertex(point:v[i].position(to:v[next],fraction:low),
                                       bulge:tan(atan(v[i].bulge)*(high-low)),
                                       start:width(v[i],low),end:width(v[i],high)))
        }
        var result = source
        result.vertices = vertices
        _ = try result.geometry()
        return result
    }
}
