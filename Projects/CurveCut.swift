import Foundation
import simd

struct CutPiece {
    let a,b: SIMD3<Double>
    let arc: CADArc?

    func edges(_ source: Segment,id: UInt64) -> [Segment] {
        if let arc {
            return arc.segments(id:id,layer:source.layer).map {
                var edge = $0
                edge.rgb = source.rgb
                return edge
            }
        }
        return [Segment(id:id,layer:source.layer,kind:"LINE",a:a,b:b,rgb:source.rgb)]
    }
}

struct CutOption {
    let title: String
    let pieces: [CutPiece]
}

struct CurveCut: Codable {
    let first,second: UInt64
    let tool: PairTool
    let choice: Int
    let extra: UInt64?
    static let invalid = CADFailure(reason:"没有可用的交点。请检查标高、边界范围和端点。修剪整圆需要两个不同的交点。")

    // Parameters increase along the line, or counterclockwise from the arc start.
    // Only the object being extended can continue outside its original domain.
    static func options(_ a: Segment,_ b: Segment,in d: Drawing,tool: PairTool) throws -> [CutOption] {
        let extend = tool == .extendLine
        guard !tool.corner, a.id != b.id, a.id != 0, b.id != 0,
              !extend || a.kind != "CIRCLE", a.kind != "LINE" || b.kind != "LINE" else { throw invalid }
        let tau = 2 * Double.pi
        func shape(_ s: Segment,full: Bool) throws -> SnapGeometry {
            guard s.block == nil else { throw invalid }
            if s.kind == "LINE" { return .segment(s.a,s.b) }
            guard let c = CurveEdit(in:d,id:s.id),
                  s.kind == (c.angles == nil ? "CIRCLE" : "ARC") else { throw invalid }
            let arc = d.arcs[s.id]
            return .curve(CircularFeature(id:s.id,layer:s.layer,range:0..<0,center:c.center,
                radius:c.radius,start:arc?.start ?? 0,sweep:arc?.sweep ?? tau,closed:full || arc == nil))
        }
        let source = try shape(a,full:extend)
        let boundary = try shape(b,full:false)
        let curve = CurveEdit(in:d,id:a.id)
        let start = curve?.angles?.x ?? 0
        let end = d.arcs[a.id]?.sweep ?? (curve == nil ? 1 : tau)
        let delta = a.b-a.a
        var hits = [Double]()
        source.intersections(with:boundary,unboundedLine:extend && curve == nil) { p in
            let t: Double
            if let curve {
                let v = p-curve.center
                t = CADArc.normalized(atan2(v.y,v.x)-start)
            } else { t = simd_dot(p-a.a,delta)/simd_dot(delta,delta) }
            if t.isFinite && !hits.contains(where:{ abs($0-t) < 1e-10 }) { hits.append(t) }
        }
        hits.sort()
        func piece(_ lo: Double,_ hi: Double) throws -> CutPiece {
            if let curve {
                let arc = try CADArc(center:curve.center,radius:curve.radius,start:start+lo,end:start+hi)
                return CutPiece(a:arc.point(0),b:arc.point(1),arc:arc)
            }
            let p = lo == 0 ? a.a : a.a+delta*lo
            let q = hi == 1 ? a.b : a.a+delta*hi
            guard p != q, simd_distance(p,q).isFinite else { throw invalid }
            return CutPiece(a:p,b:q,arc:nil)
        }
        let eps = 1e-10
        var choices = [CutOption]()
        if a.kind == "CIRCLE" {
            guard hits.count == 2, hits[1]-hits[0] < tau-eps else { throw invalid }
            for i in 0...1 {
                let part = try piece(hits[i],hits[1-i])
                let degrees = hits[i]*180 / .pi
                choices.append(CutOption(title:String(format:"从 %.2f° 逆时针保留 %.2f°",degrees,
                    CADArc.normalized(hits[1-i]-hits[i])*180 / .pi),pieces:[part]))
            }
        } else if extend {
            if let lo = hits.last(where:{ curve == nil ? $0 < -eps : $0 > end+eps && $0 < tau-eps }) {
                choices.append(CutOption(title:"延伸起点",pieces:[try piece(lo,end)]))
            }
            if let hi = hits.first(where:{ $0 > end+eps && (curve == nil || $0 < tau-eps) }) {
                choices.append(CutOption(title:"延伸终点",pieces:[try piece(0,hi)]))
            }
        } else {
            let inner = hits.filter { $0 > eps && $0 < end-eps }
            guard let lo = inner.first, let hi = inner.last else { throw invalid }
            choices.append(CutOption(title:"剪去起点段",pieces:[try piece(lo,end)]))
            choices.append(CutOption(title:"剪去终点段",pieces:[try piece(0,hi)]))
            if hi > lo {
                choices.append(CutOption(title:"剪去中间段",pieces:[try piece(0,lo),try piece(hi,end)]))
            }
        }
        guard !choices.isEmpty else { throw invalid }
        return choices
    }

    func apply(to d: Drawing) throws {
        func range(_ id: UInt64) throws -> Range<Int> {
            guard let i = d.lines.firstIndex(where:{ $0.id == id }),
                  let j = d.lines.lastIndex(where:{ $0.id == id }),
                  i == j || d.lines[i].kind != "LINE",
                  d.lines[i...j].allSatisfy({ $0.id == id && $0.block == nil && $0.kind == d.lines[i].kind })
            else { throw Self.invalid }
            return i..<(j+1)
        }
        let span = try range(first)
        let a = d.lines[span.lowerBound], b = d.lines[try range(second).lowerBound]
        let choices = try Self.options(a,b,in:d,tool:tool)
        guard choices.indices.contains(choice) else { throw Self.invalid }
        let pieces = choices[choice].pieces
        guard (pieces.count == 2) == (extra != nil) else { throw Self.invalid }
        let edges = pieces[0].edges(a,id:first)
        if let extra {
            guard extra != 0, !d.lines.contains(where:{ $0.id == extra }) else { throw Self.invalid }
            d.lines += pieces[1].edges(a,id:extra)
            d.arcs[extra] = pieces[1].arc
        }
        guard d.lines.count-span.count+edges.count <= 1_000_000 else { throw Self.invalid }
        d.lines.replaceSubrange(span,with:edges)
        d.circles[first] = nil
        d.arcs[first] = pieces[0].arc
    }
}
