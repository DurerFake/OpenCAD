import Foundation

enum PathAudit: Equatable {
    case simple
    case conflict(Int,Int)
    case unresolved
    case limit

    init(_ path: Polyline) {
        let input = path.vertices.map {
            OCVertexData(x:$0.point.x,y:$0.point.y,bulge:$0.bulge,start:$0.start,end:$0.end)
        }
        let result = oc_audit_polyline(input,input.count,path.closed ? 1 : 0)
        switch result.status {
        case 1: self = .simple
        case 0: self = .conflict(result.first,result.second)
        case -2: self = .limit
        default: self = .unresolved
        }
    }

    var message: String {
        switch self {
        case .simple: return "中心线未发现自交。检查不含线宽。"
        case let .conflict(i,j): return "第 \(i+1) 段与第 \(j+1) 段相交、相触或重叠。段号按起始顶点编号。"
        case .limit: return "候选线段过多，未能完成中心线检查。"
        case .unresolved: return "存在退化线段或超出计算精度，无法确认中心线。"
        }
    }

    var indices: [Int] {
        if case let .conflict(i,j) = self { return [i,j] }
        return []
    }

    func marks(in path: Polyline) -> [Segment] {
        var result = [Segment]()
        for i in indices where i >= 0 && i < path.edgeCount {
            var edge = path
            edge.closed = false
            edge.vertices = [path.vertices[i],path.vertices[(i+1)%path.vertices.count]]
            if let geometry = try? edge.geometry() { result += geometry.edges }
        }
        return result
    }
}
