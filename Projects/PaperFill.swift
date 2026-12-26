import Foundation
import simd

// Clip model triangles after projection. Keep the fourth component as the
// gradient coordinate, including at intersections introduced by clipping.
struct PaperFill {
    typealias V = SIMD2<Double>
    private struct P {
        let xyzu: SIMD4<Double>
        let v: Double
        var x: Double { xyzu.x }
        var y: Double { xyzu.y }
        var z: Double { xyzu.z }
        init(_ x: Double,_ y: Double,_ z: Double,_ u: Double,_ v: Double = 0) {
            xyzu = SIMD4(x,y,z,u)
            self.v = v
        }
        func mix(_ next: P,_ t: Double) -> P {
            let q = xyzu + (next.xyzu-xyzu)*t
            return P(q.x,q.y,q.z,q.w,v+(next.v-v)*t)
        }
    }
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
                    let cut = previous.mix(point,t)
                    guard cut.x.isFinite, cut.y.isFinite, cut.z.isFinite, cut.xyzu.w.isFinite, cut.v.isFinite else { throw Hatch.invalid }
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

    private func clippedTriangle(_ projected: [P],budget: inout Int,
                                 emit: ([P]) throws -> Void) throws {
        let clipped = try clip(projected,to:rectangle,budget:&budget)
        guard clipped.count >= 3 else { return }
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

    func surfaces(from model: Drawing,to page: Drawing,hidden: Set<String>,budget: inout Int) throws {
        let light = simd_normalize(viewport.right*0.35-viewport.up*0.45+viewport.normal)
        func vertex(_ p: SIMD3<Double>) throws -> P {
            let xy = viewport.project(p), z = viewport.depth(p)
            guard xy.x.isFinite, xy.y.isFinite, z.isFinite else { throw Hatch.invalid }
            return P(xy.x,xy.y,z,0)
        }
        func position(_ p: P) -> SIMD3<Double> { .init(p.x,p.y,p.z) }
        for ribbon in [false,true] {
            let faces = ribbon ? model.ribbons : model.faces
            for (i,face) in faces.enumerated() {
                if i % 1024 == 0 { try Task.checkCancellation() }
                guard model.visible(face.layer,block:face.block,hidden:hidden) else { continue }
                let n = simd_cross(face.b-face.a,face.c-face.a)
                let length = simd_length(n)
                guard length.isFinite, length > 0, simd_dot(n,viewport.normal) != 0 else { continue }
                let intensity = abs(simd_dot(n/length,light))
                let rgb = face.rgb ?? model.layerInfo[face.layer]?.rgb
                let vertices = try [vertex(face.a),vertex(face.b),vertex(face.c)]
                try clippedTriangle(vertices,budget:&budget) { polygon in
                    guard polygon.count > 2 else { return }
                    let a = position(polygon[0])
                    for j in 2..<polygon.count {
                        let b = position(polygon[j-1]), c = position(polygon[j])
                        if (b.x-a.x)*(c.y-a.y) == (c.x-a.x)*(b.y-a.y) { continue }
                        guard page.faces.count+page.ribbons.count < 1000000 else { throw Hatch.dense }
                        let copy = Face(layer:face.layer,a:a,b:b,c:c,rgb:rgb,paperLight:intensity)
                        if ribbon { page.ribbons.append(copy) } else { page.faces.append(copy) }
                    }
                }
            }
        }
    }

    func project(_ fill: Hatch,budget: inout Int,limit: Int) throws -> Hatch? {
        var result = fill
        result.block = nil
        result.original = nil
        result.followsLayer = false
        result.triangles = []
        result.gradientV = []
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
                result.triangles += [a.xyzu,b.xyzu,c.xyzu]
                if fill.gradientPreset != nil { result.gradientV += [a.v,b.v,c.v] }
                include(a.x,a.y)
                include(b.x,b.y)
                include(c.x,c.y)
            }
        }
        for i in stride(from:0,to:fill.triangles.count,by:3) {
            if i % 3072 == 0 { try Task.checkCancellation() }
            let projected = (i..<(i+3)).map { j -> P in
                let p = fill.triangles[j]
                let point = SIMD3(p.x,p.y,p.z)
                let q = viewport.project(point)
                return P(q.x,q.y,viewport.depth(point),p.w,fill.gradientPreset == nil ? 0 : fill.gradientV[j])
            }
            try clippedTriangle(projected,budget:&budget,emit:emit)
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
        var z0 = Double.infinity, z1 = -Double.infinity
        for p in result.triangles { z0 = min(z0,p.z); z1 = max(z1,p.z) }
        for p in result.strokes { z0 = min(z0,p.z); z1 = max(z1,p.z) }
        result.bounds = [.init(low.x,low.y,z0),.init(high.x,high.y,z1)]
        return result
    }
}
