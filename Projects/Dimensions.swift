import Foundation

enum DimensionAxis: String, Codable, CaseIterable {
    case aligned = "对齐", horizontal = "水平", vertical = "垂直"
    case radius = "半径", diameter = "直径", arcLength = "弧长", angle = "圆心角"

    case ordinateX = "X 坐标", ordinateY = "Y 坐标"

    var isOrdinate: Bool { self == .ordinateX || self == .ordinateY }

    static func choices(for kind: String) -> [Self] {
        switch kind {
        case "CIRCLE": return [.radius,.diameter,.ordinateX,.ordinateY]
        case "ARC": return [.radius,.diameter,.arcLength,.angle,.ordinateX,.ordinateY]
        default: return [.aligned,.horizontal,.vertical,.ordinateX,.ordinateY]
        }
    }
}

struct DimensionChange: Codable {
    let line: UInt64
    let style: DimensionStyle?
    // Pre-multiple-dimension histories have no slot. They own slot zero.
    var slot: Int?
}

extension DimensionAxis {
    var command: String {
        switch self {
        case .aligned: return "DIMALIGNED"
        case .horizontal: return "DIMLINEAR H"
        case .vertical: return "DIMLINEAR V"
        case .radius: return "DIMRADIUS"
        case .diameter: return "DIMDIAMETER"
        case .arcLength: return "DIMARC"
        case .angle: return "DIMANGULAR"
        case .ordinateX: return "DIMORDINATE X"
        case .ordinateY: return "DIMORDINATE Y"
        }
    }
}

extension DimensionStyle {
    func applying(_ command: String,kind: String) throws -> Self {
        let tokens = command.uppercased().split(whereSeparator:{ $0.isWhitespace })
        let invalid = CADFailure(reason:"请按所选对象的命令输入偏移，可追加字高和 0 到 8 位的小数精度。")
        guard let choice = DimensionAxis.choices(for:kind).first(where:{
            tokens.starts(with:$0.command.split(separator:" "))
        }) else { throw invalid }
        var args = Array(tokens.dropFirst(choice.command.split(separator:" ").count))
        var result = self
        if choice.isOrdinate {
            if let first = args.first, let point = OrdinateFeature(rawValue:String(first)) {
                guard OrdinateFeature.choices(kind).contains(point) else { throw invalid }
                result.feature = point
                args.removeFirst()
            }
            if let first = args.first, first.hasPrefix("@") {
                let xy = first.dropFirst().split(separator:",",omittingEmptySubsequences:false)
                guard xy.count == 2, let x = Double(xy[0]), let y = Double(xy[1]),
                      x.isFinite, y.isFinite else { throw invalid }
                result.datum = SIMD2(x,y)
                args.removeFirst()
            }
        }
        guard (1...3).contains(args.count), let distance = Double(args[0]),
              distance.isFinite, distance != 0 else { throw invalid }
        result.axis = choice
        result.offset = distance
        if args.count >= 2 {
            guard let size = Double(args[1]), size.isFinite, size > 0 else { throw invalid }
            result.height = size
        }
        if args.count == 3 {
            guard let digits = Int(args[2]), (0...8).contains(digits) else { throw invalid }
            result.precision = digits
        }
        return result
    }
}

struct DimensionStyle: Codable, Equatable {
    var axis = DimensionAxis.aligned
    var offset: Double
    var height: Double
    var precision = 2
    var prefix = ""
    var suffix = ""
    // Fraction along the source sweep. Optional for projects saved before radial dimensions.
    var position: Double?
    var datum: SIMD2<Double>?
    var feature: OrdinateFeature?

    func geometry(_ line: Segment) throws -> (edges:[Segment],label:CADLabel) {
        typealias Point = SIMD3<Double>
        let bad = CADFailure(reason:"请检查标注方向、偏移量和文字高度。此方向的投影长度必须大于零。")
        let a = line.a, b = line.b, delta = b-a
        let length = hypot(delta.x,delta.y)
        guard line.kind == "LINE", line.id != 0, a.z == b.z, length.isFinite, length > 0,
              height > 0, height.isFinite, offset.isFinite, offset != 0, (0...8).contains(precision),
              prefix.count <= 64, suffix.count <= 64 else { throw bad }
        if axis.isOrdinate { return try ordinate(line,curve:nil) }
        let u: Point
        let value: Double
        switch axis {
        case .aligned: u = delta/length; value = length
        case .horizontal: u = .init(delta.x < 0 ? -1 : 1,0,0); value = abs(delta.x)
        case .vertical: u = .init(0,delta.y < 0 ? -1 : 1,0); value = abs(delta.y)
        default: throw bad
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

extension DimensionStyle {
    func geometry(_ line: Segment,curve: CurveEdit?) throws -> (edges:[Segment],label:CADLabel) {
        guard let curve else { return try geometry(line) }
        typealias Point = SIMD3<Double>
        let bad = CADFailure(reason:"请检查标注类型、字高和偏移。向内偏移必须小于半径。")
        if axis.isOrdinate { return try ordinate(line,curve:curve) }
        let center = curve.center, radius = curve.radius
        let fraction = position ?? 0.5
        guard line.block == nil, line.id == curve.id, line.id != 0,
              line.kind == (curve.angles == nil ? "CIRCLE" : "ARC"),
              DimensionAxis.choices(for:line.kind).contains(axis),
              height > 0, height.isFinite, offset.isFinite, offset != 0, radius+offset > 0,
              (0...8).contains(precision), (0...1).contains(fraction),
              prefix.count <= 64, suffix.count <= 64 else { throw bad }
        let arc = try curve.geometry().arc
        let start = arc?.start ?? 0, sweep = arc?.sweep ?? (2 * Double.pi)
        func unit(_ t: Double) -> Point {
            let a = start+sweep*t
            return Point(cos(a),sin(a),0)
        }
        func normal(_ u: Point) -> Point { Point(-u.y,u.x,0) }
        var edges = [Segment]()
        func add(_ a: Point,_ b: Point) throws {
            guard a != b, (a.x+a.y+a.z+b.x+b.y+b.z).isFinite else { throw bad }
            edges.append(Segment(id:line.id,layer:line.layer,kind:"LOCAL_DIMENSION",a:a,b:b))
        }
        func arrow(_ tip: Point,_ direction: Point,_ size: Double) throws {
            let base = tip+direction*size
            let wing = normal(direction)*(size*0.25)
            try add(tip,base+wing)
            try add(tip,base-wing)
        }
        let side = offset > 0 ? 1.0 : -1.0
        let r = radius+offset
        let value: Double, symbol: String, textPoint: Point
        var angle: Double
        switch axis {
        case .radius,.diameter:
            let u = unit(fraction), tip = center+u*radius
            let end = center+u*r
            let size = min(height,radius*0.2,abs(offset)*0.75)
            if axis == .diameter && arc == nil {
                let opposite = center-u*radius
                try add(opposite,tip)
                try arrow(opposite,u,size)
            } else {
                try add(center,tip)
            }
            if offset > 0 { try add(tip,end) }
            try arrow(tip,u*side,size)
            angle = atan2(u.y,u.x)
            textPoint = end+normal(u)*(height*0.85)
            value = axis == .radius ? radius : radius*2
            symbol = axis == .radius ? "R" : "⌀"
        case .arcLength,.angle:
            let size = min(height,r*sweep/5,r/4)
            let steps = max(2,Int(ceil(sweep*90/Double.pi)))
            var previous = center+unit(0)*r
            for i in 1...steps {
                let next = center+unit(Double(i)/Double(steps))*r
                try add(previous,next)
                previous = next
            }
            for t in [0.0,1.0] {
                let u = unit(t)
                try add(center+u*radius,center+u*(r+side*size*0.4))
                try arrow(center+u*r,normal(u)*(t == 0 ? 1.0 : -1.0),size)
            }
            let mid = unit(0.5)
            angle = atan2(mid.x,-mid.y)
            textPoint = center+mid*(r+height*0.85)
            value = axis == .angle ? sweep*180/Double.pi : radius*sweep
            symbol = axis == .angle ? "" : "⌒"
        default: throw bad
        }
        guard value.isFinite, (textPoint.x+textPoint.y+textPoint.z).isFinite else { throw bad }
        if angle > Double.pi/2 { angle -= Double.pi }
        if angle <= -Double.pi/2 { angle += Double.pi }
        let number = String(format:"%.*f",Int32(precision),value)
        let text = prefix + symbol + number + (axis == .angle ? "°" : "") + suffix
        return (edges,CADLabel(position:textPoint,layer:line.layer,text:text,height:height,angle:angle,attachment:5))
    }
}

extension Drawing {
    func applyDimension(_ change: DimensionChange) throws {
        let key = change.line, slot = change.slot ?? 0
        guard key != 0, slot >= 0 else { throw CADFailure(reason:"标注编号无效。") }
        dimensions[key,default:[:]][slot] = change.style
        if dimensions[key]?.isEmpty == true { dimensions.removeValue(forKey:key) }
    }

    func rebuildDimensions() throws {
        guard !dimensions.isEmpty else { return }
        var sources = [UInt64:Segment]()
        for (i,line) in lines.enumerated() where dimensions[line.id] != nil && line.block == nil {
            guard line.kind == "LINE" || line.kind == "CIRCLE" || line.kind == "ARC" else { continue }
            if let first = sources[line.id] {
                guard line.kind != "LINE", first.kind == line.kind, first.layer == line.layer,
                      i > 0, lines[i-1].id == line.id else {
                    throw CADFailure(reason:"标注源对象编号不唯一。")
                }
            } else { sources[line.id] = line }
        }
        for key in dimensions.keys.sorted() {
            guard let line = sources[key], let group = dimensions[key] else {
                throw CADFailure(reason:"操作会移除尺寸标注的源对象，请先删除关联标注。")
            }
            let curve = CurveEdit(in:self,id:key)
            for (_,style) in group.sorted(by:{ $0.key < $1.key }) {
                let result = try style.geometry(line,curve:curve)
                guard lines.count+result.edges.count <= 1000000 else {
                    throw CADFailure(reason:"尺寸标注超出图纸预览容量。")
                }
                lines += result.edges
                labels.append(result.label)
            }
        }
    }
}
