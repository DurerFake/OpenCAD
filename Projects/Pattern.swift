import Foundation

enum PatternMode: String, Codable, CaseIterable {
    case grid = "矩形", polar = "环形", path = "路径"
}

struct LinePattern: Codable {
    var mode = PatternMode.grid
    var linked = true
    var count = 4
    var rows = 2
    var dx = 10.0
    var dy = 10.0
    var centerX = 0.0
    var centerY = 0.0
    var sweep = 360.0
    var rotate = true
    // Vertices relative to the source start. The first vertex is implicit.
    var vertices = [SIMD2<Double>(100,0), SIMD2<Double>(100,50)]
    var ids: [UInt64] = []

    func total() throws -> Int {
        let height = mode == .grid ? rows : 1
        guard (1...4096).contains(count), (1...4096).contains(height),
              (2...4096).contains(count * height) else {
            throw CADFailure(reason:"阵列总数需为 2 至 4096，含源对象。")
        }
        return count * height
    }

    func prepared(previous: LinePattern?) throws -> LinePattern {
        let n = try total()
        var next = self
        next.ids = Array((previous?.ids ?? []).prefix(n-1))
        while next.ids.count < n-1 { next.ids.append(UInt64.random(in:(1 << 63)...UInt64.max)) }
        return next
    }

    func copies(of line: Segment) throws -> [Segment] {
        let n = try total()
        let invalid = CADFailure(reason:"请检查阵列间距、中心、角度或路径坐标。")
        guard ids.count == n-1, Set(ids).count == ids.count, !ids.contains(line.id),
              line.id != 0, line.kind == "LINE", line.a.z == line.b.z, line.a != line.b else { throw invalid }
        typealias XY = SIMD2<Double>
        let start = XY(line.a.x,line.a.y)
        var points = [XY.zero]
        var distances = [0.0]
        var angles = [Double]()
        switch mode {
        case .grid:
            guard count == 1 || dx != 0, rows == 1 || dy != 0 else { throw invalid }
        case .polar:
            guard sweep.isFinite, abs(sweep) <= 360, sweep != 0,
                  rotate || start != XY(centerX,centerY) else { throw invalid }
        case .path:
            guard !vertices.isEmpty, vertices.count <= 1024 else { throw invalid }
            for vertex in vertices {
                let delta = vertex - points[points.count-1]
                let length = hypot(delta.x,delta.y)
                let next = distances[distances.count-1] + length
                guard next.isFinite, next > distances[distances.count-1] else { throw invalid }
                points.append(vertex)
                distances.append(next)
                angles.append(atan2(delta.y,delta.x))
            }
        }
        var result = [Segment]()
        var leg = 0
        for i in 1..<n {
            var offset = XY.zero
            var pivot = start
            var angle = 0.0
            switch mode {
            case .grid:
                offset = XY(Double(i % count)*dx,Double(i / count)*dy)
            case .polar:
                pivot = XY(centerX,centerY)
                angle = sweep * .pi / 180 * Double(i) / Double(abs(sweep) == 360 ? n : n-1)
            case .path:
                let target = distances[distances.count-1] * (Double(i)/Double(n-1))
                while leg+1 < angles.count && distances[leg+1] <= target { leg += 1 }
                let fraction = (target-distances[leg]) / (distances[leg+1]-distances[leg])
                offset = points[leg] + (points[leg+1]-points[leg])*fraction
                angle = angles[leg]-angles[0]
            }
            let c = cos(angle), s = sin(angle)
            func turn(_ v: XY) -> XY { XY(v.x*c-v.y*s,v.x*s+v.y*c) }
            let origin = angle == 0 ? start + offset : pivot + turn(start-pivot) + offset
            let vector = XY(line.b.x-line.a.x,line.b.y-line.a.y)
            let end = origin + (rotate ? turn(vector) : vector)
            guard origin.x.isFinite, origin.y.isFinite, end.x.isFinite, end.y.isFinite,
                  origin != end else { throw invalid }
            result.append(Segment(id:ids[i-1],layer:line.layer,kind:"LINE",
                                  a:.init(origin.x,origin.y,line.a.z),b:.init(end.x,end.y,line.b.z),rgb:line.rgb))
        }
        return result
    }
}

extension Drawing {
    // Linked copies are materialized after replay, so changes to the source
    // update every member. Switching to ordinary copies freezes them at this edit.
    func materialize(_ pattern: LinePattern, source: UInt64) throws {
        let matches = lines.filter { $0.id == source }
        guard matches.count == 1, let line = matches.first else {
            throw CADFailure(reason:"找不到唯一的阵列源直线。请先解除关联，再删除源对象。")
        }
        let ids = Set(pattern.ids)
        guard !lines.contains(where:{ ids.contains($0.id) }) else {
            throw CADFailure(reason:"阵列图元编号冲突。")
        }
        lines.append(contentsOf:try pattern.copies(of:line))
        if pattern.linked {
            for id in ids { owners[id] = source }
        }
    }
}
