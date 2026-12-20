import SwiftUI

private typealias XYZ = SIMD3<Double>

private func point(_ p: XYZ) -> OCPoint {
    OCPoint(x:p.x,y:p.y,z:p.z)
}

private func box(_ a: XYZ,_ b: XYZ,_ c: XYZ? = nil) -> OCBox {
    let t = c ?? a
    let low = OCPoint(x:min(a.x,b.x,t.x),y:min(a.y,b.y,t.y),z:min(a.z,b.z,t.z))
    let high = OCPoint(x:max(a.x,b.x,t.x),y:max(a.y,b.y,t.y),z:max(a.z,b.z,t.z))
    return OCBox(low:low,high:high)
}

// The fallback is an implicit range, without allocating one entry per object.
struct HitIndices: RandomAccessCollection {
    let startIndex = 0
    let endIndex: Int
    let matches: [Int32]?
    subscript(position: Int) -> Int {
        if let matches { return Int(matches[position]) }
        return position
    }
}

final class PickIndex {
    private let tree: OpaquePointer
    private let count: Int
    init?(count: Int, bounds: (Int) -> OCBox) {
        guard (256...4000000).contains(count) else { return nil }
        let boxes = (0..<count).map(bounds)
        guard let result = boxes.withUnsafeBufferPointer({ oc_index_build($0.baseAddress,Int32(count)) })
        else { return nil }
        self.count = count
        tree = result
    }
    deinit { oc_index_free(tree) }

    static func query(_ index: PickIndex?,_ window: OCPickWindow,count: Int) -> HitIndices {
        let all = HitIndices(endIndex:count,matches:nil)
        guard let index, index.count == count else { return all }
        let limit = min(32768,count/2)
        var hits = [Int32](repeating:0,count:limit)
        let n = hits.withUnsafeMutableBufferPointer {
            oc_index_query(index.tree,window,$0.baseAddress,Int32(limit))
        }
        guard n >= 0 else { return all }
        return HitIndices(endIndex:Int(n),matches:hits)
    }
}

extension Camera {
    func pickWindow(_ tap: CGPoint,in d: Drawing,size: CGSize,reach: Double) -> OCPickWindow {
        let c = cos(yaw), s = sin(yaw), u = cos(pitch), v = sin(pitch)
        let scale = Double(min(size.width,size.height))*0.86*zoom
        return OCPickWindow(center:point(d.center),right:OCPoint(x:c,y:-s,z:0),
                            up:OCPoint(x:s*u,y:c*u,z:-v),extent:d.extent,scale:scale,
                            x:Double(tap.x-size.width/2-offset.width),
                            y:Double(size.height/2+offset.height-tap.y),reach:reach)
    }
}

struct VertexGroup {
    let id: UInt64
    let range: Range<Int>
    let bounds: OCBox
}

extension Drawing {
    func buildPickIndices() {
        lineIndex = PickIndex(count:lines.count) { i in
            let line = self.lines[i]
            return box(line.a,line.b)
        }
        faceIndex = PickIndex(count:faces.count) { i in
            let face = self.faces[i]
            return box(face.a,face.b,face.c)
        }
        curveIndex = PickIndex(count:curves.count) { i in
            let f = self.curves[i]
            // Include the analytic center and extrema even when no sampled
            // vertex is near them. Enclose actual display edges as well.
            let radius = f.ellipse?.major ?? f.radius
            let delta = XYZ(radius,radius,0)
            var low = f.center-delta, high = f.center+delta
            for j in f.range {
                let line = self.lines[j]
                for k in 0..<3 {
                    low[k] = min(low[k],line.a[k],line.b[k])
                    high[k] = max(high[k],line.a[k],line.b[k])
                }
            }
            return box(low,high)
        }
        vertexGroups.removeAll(keepingCapacity:true)
        for path in polylines.values {
            let n = path.vertices.count
            for start in stride(from:0,to:n,by:16) {
                let end = min(n,start+16)
                var low = path.vertices[start].point, high = low
                for i in start..<end {
                    let vertex = path.vertices[i]
                    let next = i < path.edgeCount && abs(vertex.bulge) < 1e-12 ?
                        path.vertices[(i+1)%n].point : vertex.point
                    for k in 0..<2 {
                        low[k] = min(low[k],vertex.point[k],next[k])
                        high[k] = max(high[k],vertex.point[k],next[k])
                    }
                }
                let bounds = box(XYZ(low.x,low.y,path.z),XYZ(high.x,high.y,path.z))
                vertexGroups.append(VertexGroup(id:path.id,range:start..<end,bounds:bounds))
            }
        }
        vertexIndex = PickIndex(count:vertexGroups.count) { self.vertexGroups[$0].bounds }
    }
}
