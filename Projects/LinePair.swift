import Foundation
import simd

enum PairTool: String, CaseIterable, Codable {
    case trim = "TRIM", extendLine = "EXTEND", bevel = "CHAMFER", round = "FILLET"
    var title: String {
        switch self {
        case .trim: return "修剪"
        case .extendLine: return "延伸"
        case .bevel: return "倒角"
        case .round: return "圆角"
        }
    }
    var corner: Bool { self == .bevel || self == .round }
}

struct LinePair: Codable {
    let first, second: UInt64
    let firstStart, secondStart: Bool
    let tool: PairTool
    let amount: Double

    // The chosen endpoint moves. Orient both lines from their fixed end.
    @discardableResult
    func apply(to lines: inout [Segment], newID: UInt64) throws -> CADArc? {
        let invalid = CADFailure(reason:"两条直线无法按当前端点和参数相交，请调整选点或距离。")
        let left = lines.indices.filter { lines[$0].id == first }
        let right = lines.indices.filter { lines[$0].id == second }
        guard left.count == 1, right.count == 1, first != second, first != 0, second != 0,
              let i = left.first, let j = right.first, lines[i].kind == "LINE", lines[j].kind == "LINE" else { throw invalid }
        let a = lines[i], b = lines[j]
        let p = firstStart ? a.b : a.a
        let q = firstStart ? a.a : a.b
        let r = secondStart ? b.b : b.a
        let s = secondStart ? b.a : b.b
        func point(_ p: SIMD3<Double>) -> OCPoint { .init(x:p.x,y:p.y,z:p.z) }
        var hit = OCPoint()
        var t = 0.0, u = 0.0
        guard oc_intersection(point(p),point(q),point(r),point(s),&hit,&t,&u) == 1 else { throw invalid }
        let v = SIMD3(hit.x,hit.y,hit.z)
        func replace(_ line: Segment, _ start: Bool, _ value: SIMD3<Double>) -> Segment {
            Segment(id:line.id,layer:line.layer,kind:line.kind,a:start ? value : line.a,b:start ? line.b : value,rgb:line.rgb)
        }
        if !tool.corner {
            guard u >= 0, u <= 1, t > 0, tool == .trim ? t < 1 : t > 1 else { throw invalid }
            lines[i] = replace(a,firstStart,v)
            return nil
        }
        guard amount.isFinite, amount > 0, t > 0, u > 0, !lines.contains(where:{ $0.id == newID }) else { throw invalid }
        let x = simd_normalize(p-v), y = simd_normalize(r-v)
        let half = 0.5*acos(min(1,max(-1,simd_dot(x,y))))
        let cut = tool == .round ? amount/tan(half) : amount
        guard cut > 0, cut < simd_distance(p,v), cut < simd_distance(r,v) else { throw invalid }
        let from = v+x*cut, to = v+y*cut
        lines[i] = replace(a,firstStart,from)
        lines[j] = replace(b,secondStart,to)
        if tool == .bevel {
            lines.append(Segment(id:newID,layer:a.layer,kind:"LINE",a:from,b:to))
        } else {
            let center = v + simd_normalize(x+y)*(amount/sin(half))
            let start = from-center, end = to-center
            let angle = atan2(start.y,start.x)
            let sweep = atan2(start.x*end.y-start.y*end.x,simd_dot(start,end))
            guard center.x.isFinite, center.y.isFinite, sweep.isFinite else { throw invalid }
            let last = atan2(end.y,end.x)
            let curve = try CADArc(center:center,radius:amount,
                                   start:sweep > 0 ? angle : last,end:sweep > 0 ? last : angle)
            var previous = from
            for step in 1...48 {
                let z = angle + sweep*Double(step)/48
                let next = step == 48 ? to : center + SIMD3(cos(z),sin(z),0)*amount
                lines.append(Segment(id:newID,layer:a.layer,kind:"ARC",a:previous,b:next))
                previous = next
            }
            return curve
        }
        return nil
    }
}
