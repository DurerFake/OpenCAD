import Foundation

extension Polyline {
    static var offsetUsage: CADFailure {
        CADFailure(reason:"输入 OFFSET 和非零距离，正数向左，负数向右。末尾可加 ROUND 连接外角。")
    }

    func offset(command: String) throws -> Polyline {
        let words = command.uppercased().split(whereSeparator:{ $0.isWhitespace })
        guard words.count == 2 || (words.count == 3 && words.last == "ROUND"),
              words[0] == "OFFSET", let distance = Double(words[1]), distance.isFinite,
              distance != 0 else { throw Self.offsetUsage }
        return try offset(distance:distance,rounded:words.count == 3)
    }

    func offset(distance: Double,rounded: Bool) throws -> Polyline {
        guard (2...100000).contains(vertices.count) else { throw Self.invalid }
        let input = vertices.map { OCVertexData(x:$0.point.x,y:$0.point.y,bulge:$0.bulge,start:$0.start,end:$0.end) }
        let capacity = min(100000,vertices.count*2)
        var output = [OCVertexData](repeating:OCVertexData(),count:capacity)
        let count = oc_offset_polyline(input,input.count,closed ? 1 : 0,distance,rounded ? 1 : 0,&output,capacity)
        guard count >= 2, count <= capacity else {
            throw CADFailure(reason:"偏移后无法得到单条有效路径。请减小距离或检查自交、折返、圆弧半径和路径复杂度。")
        }
        var copy = self
        copy.id = Self.newID
        copy.vertices = output.prefix(count).map {
            PolyVertex(point:.init($0.x,$0.y),bulge:$0.bulge,start:$0.start,end:$0.end)
        }
        _ = try copy.geometry()
        return copy
    }
}
