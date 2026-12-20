import Foundation
import simd

// Clip model triangles after projection. Keep the fourth component as the
// gradient coordinate, including at intersections introduced by clipping.
struct PaperFill {
    typealias V = SIMD2<Double>
    typealias P = SIMD4<Double>
    let viewport: PaperProjection
    let mask: PaperMask
    private let rectangle: [V]
    private let pieces: [[V]]

    init(_ viewport: PaperProjection,mask: PaperMask) throws {
        self.viewport = viewport
        self.mask = mask
        let a = mask.low, b = mask.high
        rectangle = [a,V(b.x,a.y),b,V(a.x,b.y)]
        switch mask.boundary {
        case .rectangle:
            pieces = []
        case .ellipse(let center,let u,let v):
            let det = u.x*v.y-u.y*v.x
            guard det.isFinite, det != 0 else { throw Hatch.invalid }
            var ring = [V]()
            for i in 0..<256 {
                let t = Double(i) * (det > 0 ? 1 : -1) * Double.pi / 128
                ring.append(center + u*cos(t) + v*sin(t))
            }
            pieces = [ring]
        case .polygon(let points):
            // Use the same even/odd decomposition as model fills. A single
            // input triangle may produce several disconnected paper regions.
            let path = Polyline(id:1,layer:"0",closed:true,vertices:points.map { PolyVertex(point:$0) })
            let mesh = try Hatch(layer:"0",paths:[path],gradient:false,angle:0,rows:[])
            var result = [[V]]()
            for i in stride(from:0,to:mesh.triangles.count,by:3) {
                let t = mesh.triangles[i..<(i+3)].map { V($0.x,$0.y) }
                let u = t[1]-t[0], v = t[2]-t[0]
                if u.x*v.y > u.y*v.x { result.append(t) }
            }
            guard !result.isEmpty else { throw Hatch.invalid }
            pieces = result
        }
    }

    private func clip(_ input: [P],to edges: [V],budget: inout Int) throws -> [P] {
        var polygon = input
        var start = edges[edges.count-1]
        for end in edges {
            guard var previous = polygon.last else { break }
            budget -= polygon.count
            guard budget >= 0 else { throw Hatch.dense }
            let delta = end-start
            func side(_ v: P) -> Double { delta.x*(v.y-start.y)-delta.y*(v.x-start.x) }
            var distance = side(previous)
            var output = [P]()
            for point in polygon {
                let next = side(point)
                guard next.isFinite else { throw Hatch.invalid }
                if (distance < 0) != (next < 0) {
                    let t = distance/(distance-next)
                    let cut = previous + (point-previous)*t
                    guard cut.x.isFinite, cut.y.isFinite, cut.w.isFinite else { throw Hatch.invalid }
                    output.append(cut)
                }
                if next >= 0 { output.append(point) }
                previous = point
                distance = next
            }
            polygon = output
            start = end
        }
        return polygon
    }

    func project(_ fill: Hatch,budget: inout Int,limit: Int) throws -> Hatch? {
        var result = fill
        result.block = nil
        result.original = nil
        result.followsLayer = false
        result.triangles = []
        result.strokes = []
        result.area = 0
        var low = V(repeating:.infinity), high = V(repeating:-.infinity)
        func include(_ x: Double,_ y: Double) {
            low = simd_min(low,V(x,y))
            high = simd_max(high,V(x,y))
        }
        func emit(_ polygon: [P]) throws {
            guard polygon.count >= 3 else { return }
            let a = polygon[0]
            for i in 2..<polygon.count {
                let b = polygon[i-1], c = polygon[i]
                let cross = (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
                if cross == 0 { continue }
                guard cross.isFinite, result.vertexCount+3 <= limit else { throw Hatch.dense }
                result.area += abs(cross)*0.5
                result.triangles += [a,b,c]
                include(a.x,a.y)
                include(b.x,b.y)
                include(c.x,c.y)
            }
        }
        for i in stride(from:0,to:fill.triangles.count,by:3) {
            if i % 3072 == 0 { try Task.checkCancellation() }
            let projected = fill.triangles[i..<(i+3)].map { p -> P in
                let q = viewport.project(.init(p.x,p.y,p.z))
                return P(q.x,q.y,0,p.w)
            }
            let clipped = try clip(projected,to:rectangle,budget:&budget)
            guard clipped.count >= 3 else { continue }
            if pieces.isEmpty {
                try emit(clipped)
            } else if case .ellipse(let center,_,_) = mask.boundary,
                      clipped.allSatisfy({ mask.contains(center+(V($0.x,$0.y)-center)/cos(Double.pi/256)) }) {
                try emit(clipped)
            } else {
                for piece in pieces {
                    try emit(clip(clipped,to:piece,budget:&budget))
                }
            }
        }
        for i in stride(from:0,to:fill.strokes.count,by:2) {
            if i % 4096 == 0 { try Task.checkCancellation() }
            guard let (a,b) = viewport.clip(fill.strokes[i],fill.strokes[i+1]) else { continue }
            budget -= mask.cost
            guard budget >= 0 else { throw Hatch.dense }
            try mask.pieces(a,b) { p,q in
                guard result.vertexCount+2 <= limit else { throw Hatch.dense }
                result.strokes += [p,q]
                include(p.x,p.y)
                include(q.x,q.y)
            }
        }
        guard result.vertexCount > 0 else { return nil }
        result.bounds = [.init(low.x,low.y,0),.init(high.x,high.y,0)]
        return result
    }
}
