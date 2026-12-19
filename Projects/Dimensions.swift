import Foundation

enum DimensionAxis: String, Codable, CaseIterable {
    case aligned = "对齐", horizontal = "水平", vertical = "垂直"
}

struct DimensionChange: Codable {
    let line: UInt64
    let style: DimensionStyle?
}

struct DimensionStyle: Codable, Equatable {
    var axis = DimensionAxis.aligned
    var offset: Double
    var height: Double
    var precision = 2
    var prefix = ""
    var suffix = ""

    func geometry(_ line: Segment) throws -> (edges:[Segment],label:CADLabel) {
        typealias Point = SIMD3<Double>
        let bad = CADFailure(reason:"请检查标注方向、偏移量和文字高度。此方向的投影长度必须大于零。")
        let a = line.a, b = line.b, delta = b-a
        let length = hypot(delta.x,delta.y)
        guard line.kind == "LINE", line.id != 0, a.z == b.z, length.isFinite, length > 0,
              height > 0, height.isFinite, offset.isFinite, offset != 0, (0...8).contains(precision),
              prefix.count <= 64, suffix.count <= 64 else { throw bad }
        let u: Point
        let value: Double
        switch axis {
        case .aligned: u = delta/length; value = length
        case .horizontal: u = .init(delta.x < 0 ? -1 : 1,0,0); value = abs(delta.x)
        case .vertical: u = .init(0,delta.y < 0 ? -1 : 1,0); value = abs(delta.y)
        }
        guard value > length*1e-14 else { throw bad }
        let normal = Point(-u.y,u.x,0)
        let advance = delta.x*normal.x+delta.y*normal.y
        let distance = offset + (offset > 0 ? max(0,advance) : min(0,advance))
        let p = a + normal*distance
        let q = p + u*value
        let side = normal * (offset > 0 ? 1.0 : -1.0)
        let size = min(height,value/4)
        var edges = [Segment]()
        func add(_ x: Point,_ y: Point) throws {
            guard x != y, (x.x+x.y+x.z+y.x+y.y+y.z).isFinite else { throw bad }
            edges.append(Segment(id:line.id,layer:line.layer,kind:"LOCAL_DIMENSION",a:x,b:y))
        }
        try add(a,p+side*(size*0.4))
        try add(b,q+side*(size*0.4))
        try add(p,q)
        for (tip,direction) in [(p,u),(q,-u)] {
            let base = tip+direction*size
            let wing = normal*(size*0.25)
            try add(tip,base+wing)
            try add(tip,base-wing)
        }
        let text = prefix + String(format:"%.*f",Int32(precision),value) + suffix
        var angle = atan2(u.y,u.x)
        if angle > Double.pi/2 { angle -= Double.pi }
        if angle <= -Double.pi/2 { angle += Double.pi }
        let center = p + (q-p)*0.5 + side*(height*0.85)
        guard (center.x+center.y).isFinite else { throw bad }
        return (edges,CADLabel(position:center,layer:line.layer,text:text,height:height,angle:angle,attachment:5))
    }
}

extension Drawing {
    func rebuildDimensions() throws {
        guard !dimensions.isEmpty else { return }
        var sources = [UInt64:Segment]()
        for line in lines where line.kind == "LINE" && dimensions[line.id] != nil {
            guard sources.updateValue(line,forKey:line.id) == nil else {
                throw CADFailure(reason:"标注源直线编号不唯一。")
            }
        }
        for key in dimensions.keys.sorted() {
            guard let line = sources[key], let style = dimensions[key] else {
                throw CADFailure(reason:"操作会移除尺寸标注的源直线，请先删除关联标注。")
            }
            let result = try style.geometry(line)
            lines += result.edges
            labels.append(result.label)
        }
    }
}
