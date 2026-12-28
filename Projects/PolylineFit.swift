import Foundation

struct PolylineMeasures {
    let length: Double
    let area: Double?
    let signedArea: Double?

    init?(_ path: Polyline) {
        guard let origin = path.vertices.first?.point, path.edgeCount > 0 else { return nil }
        var total = 0.0, signed = 0.0
        for i in 0..<path.edgeCount {
            let v = path.vertices[i]
            let a = v.point-origin, b = path.vertices[(i+1)%path.vertices.count].point-origin
            let chord = hypot(b.x-a.x,b.y-a.y)
            signed += (a.x*b.y-a.y*b.x)/2
            if abs(v.bulge) < 1e-12 { total += chord; continue }
            let angle = 4*atan(v.bulge)
            let radius = chord*(abs(v.bulge)+1/abs(v.bulge))/4
            total += radius*abs(angle)
            // Circular segment area including the sign of the sweep. The
            // series avoids subtracting nearly equal terms on shallow arcs.
            let t = angle*angle
            let delta = abs(angle) < 0.01 ? angle*t*(1-t/20+t*t/840)/6 : angle-sin(angle)
            signed += radius*radius*delta/2
        }
        guard total.isFinite, signed.isFinite else { return nil }
        length = total
        signedArea = path.closed ? signed : nil
        area = signedArea.map { abs($0) }
    }
}

extension Polyline {
    static var fitUsage: CADFailure {
        CADFailure(reason:"PEDIT FIT 生成相切圆弧。PEDIT SPLINE 0.1 将三次样条按指定误差转为折线。PEDIT DECURVE 恢复本地拟合前的节点。")
    }

    func fitting(command: String) throws -> Polyline {
        var parts = command.uppercased().split(whereSeparator:{ $0.isWhitespace })
        if parts.first == "PEDIT" { parts.removeFirst() }
        let original = fitNodes ?? vertices
        var result = self
        result.vertices = original
        if parts.count == 1 && parts.first == "DECURVE" {
            guard fitNodes != nil else { throw CADFailure(reason:"此路径没有可恢复的本地拟合记录。") }
            _ = try result.geometry()
            return result
        }
        let tolerance: Double
        if parts.count == 1 && parts.first == "FIT" { tolerance = 0 }
        else if parts.count == 2, parts.first == "SPLINE", let token = parts.last,
                let value = Double(token), value.isFinite, value > 0 { tolerance = value }
        else { throw Self.fitUsage }
        guard (3...100000).contains(original.count) else {
            throw CADFailure(reason:"拟合至少需要三个顶点。")
        }
        let input = original.map { OCVertexData(x:$0.point.x,y:$0.point.y,bulge:$0.bulge,start:$0.start,end:$0.end) }
        let capacity = tolerance == 0 ? min(100000,2*input.count) : 100000
        var output = [OCVertexData](repeating:OCVertexData(),count:capacity)
        let count = oc_fit_polyline(input,input.count,closed ? 1 : 0,tolerance,&output,capacity)
        guard (3...capacity).contains(count) else {
            throw CADFailure(reason:"无法安全拟合。请检查自交、折返、重复点或不相切的相邻圆弧。样条顶点过多时可增大误差。")
        }
        result.vertices = output.prefix(count).map {
            PolyVertex(point:.init($0.x,$0.y),bulge:$0.bulge,start:$0.start,end:$0.end)
        }
        guard result.vertices != original else {
            throw CADFailure(reason:"拟合后路径没有变化。请检查直线段的转角，或减小样条误差。")
        }
        result.fitNodes = original
        _ = try result.geometry()
        return result
    }

    // Transform the stored input as well, so restoring after a move, array,
    // copy or scale never jumps back to the original location.
    mutating func mapVertices(_ transform: (PolyVertex) -> PolyVertex) {
        let saved = fitNodes?.map(transform)
        vertices = vertices.map(transform)
        fitNodes = saved
    }

    var exportGeometry: Polyline {
        var path = self
        path.fitNodes = nil
        return path
    }
}
