import Foundation
import simd

/// Alternating source and destination points, in the selection's XY plane.
struct AlignmentGuide {
    typealias XY = SIMD2<Double>
    var points: [XY] = []
    var scale = false
    var complete: Bool { points.count == 2 || points.count == 4 }
    var prompt: String {
        switch points.count {
        case 0: return "选择第一源点"
        case 1: return "选择第一目标点"
        case 2: return "可完成平移，或选择第二源点"
        case 3: return "选择第二目标点"
        default: return "已选两对点"
        }
    }

    var command: String {
        let pairs = points.map { "\($0.x),\($0.y)" }.joined(separator:" ")
        return "ALIGN " + pairs + (points.count == 4 && scale ? " Y" : "")
    }

    init(points: [XY] = [],scale: Bool = false) {
        self.points = points
        self.scale = scale
    }

    init(tokens: [Substring]) throws {
        let usage = CADFailure(reason:"依次输入源点和目标点，可再输入第二对点。末尾 Y 表示等比缩放，例如 ALIGN 0,0 5,2 10,0 5,22 Y。")
        guard tokens.first == "ALIGN", [3,5,6].contains(tokens.count) else { throw usage }
        if tokens.count == 6 {
            guard ["Y","YES","N","NO"].contains(String(tokens[5])) else { throw usage }
            scale = tokens[5].first == "Y"
        }
        for token in tokens.dropFirst().prefix(4) {
            let fields = token.split(separator:",",omittingEmptySubsequences:false)
            guard fields.count == 2, let x = Double(fields[0]), let y = Double(fields[1]),
                  x.isFinite, y.isFinite else { throw usage }
            points.append(XY(x,y))
        }
    }

    func parameters() throws -> (pivot:XY,offset:XY,degrees:Double,factor:Double) {
        guard complete else { throw CADFailure(reason:prompt) }
        let p = points[0], q = points[1], shift = q-p
        guard p.x.isFinite, p.y.isFinite, shift.x.isFinite, shift.y.isFinite else {
            throw GroupTransform.invalid
        }
        if points.count == 2 { return (p,shift,0,1) }
        let u = points[2]-p, v = points[3]-q
        let a = hypot(u.x,u.y), b = hypot(v.x,v.y)
        guard a.isFinite, b.isFinite, a > 0, b > 0 else {
            throw CADFailure(reason:"两个源点不能重合，两个目标点也不能重合。")
        }
        let x = u/a, y = v/b
        let angle = atan2(x.x*y.y-x.y*y.x,simd_dot(x,y))*180 / Double.pi
        let factor = scale ? b/a : 1
        guard angle.isFinite, factor.isFinite, factor > 0 else { throw GroupTransform.invalid }
        return (p,shift,angle,factor)
    }
}
