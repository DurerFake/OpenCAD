import Foundation
import simd

typealias HatchPoint = SIMD2<Double>

struct HatchRow: Codable, Equatable {
    var angle: Double
    var origin = HatchPoint.zero
    var offset: HatchPoint
    var dashes = [Double]()
    var definition: String {
        let c = cos(angle), s = sin(angle)
        let fields = [angle * 180 / Double.pi,origin.x,origin.y,
                      offset.x*c + offset.y*s,offset.y*c - offset.x*s]
        return (fields + dashes).map { String($0) }.joined(separator:",")
    }

    // PAT deltas are expressed in the pattern line's coordinate system.
    static func parse(_ text: String, scale: Double, rotation: Double) throws -> [HatchRow] {
        guard scale.isFinite, scale > 0, rotation.isFinite else { throw Hatch.invalid }
        var rows = [HatchRow]()
        func rotated(_ p: HatchPoint, _ angle: Double) -> HatchPoint {
            let c = cos(angle), s = sin(angle)
            return HatchPoint(p.x*c-p.y*s,p.x*s+p.y*c)*scale
        }
        for raw in text.components(separatedBy:.newlines) {
            let line = raw.components(separatedBy:";")[0].trimmingCharacters(in:.whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("*") {
                if !rows.isEmpty { break }
                continue
            }
            let v = line.components(separatedBy:",").map { Double($0.trimmingCharacters(in:.whitespaces)) ?? .nan }
            guard (5...69).contains(v.count), v.allSatisfy({ $0.isFinite }), rows.count < 128 else { throw Hatch.invalid }
            let angle = v[0] * .pi / 180 + rotation
            rows.append(HatchRow(angle:angle,origin:rotated(.init(v[1],v[2]),rotation),
                                 offset:rotated(.init(v[3],v[4]),angle),dashes:v.dropFirst(5).map { $0*scale }))
        }
        guard !rows.isEmpty else { throw Hatch.invalid }
        return rows
    }
}

enum HatchStyle: String, Codable, CaseIterable {
    case solid = "实心", gradient = "渐变", lines = "斜线", grid = "网格", pat = "PAT"
}

enum GradientPreset: String, CaseIterable, Codable {
    case linear = "LINEAR"
    case cylinder = "CYLINDER", inverseCylinder = "INVCYLINDER"
    case sphere = "SPHERICAL", inverseSphere = "INVSPHERICAL"
    case hemisphere = "HEMISPHERICAL", inverseHemisphere = "INVHEMISPHERICAL"
    case curved = "CURVED", inverseCurved = "INVCURVED"

    var title: String {
        switch self {
        case .linear: return "线性"
        case .cylinder: return "柱面"
        case .inverseCylinder: return "反向柱面"
        case .sphere: return "球面"
        case .inverseSphere: return "反向球面"
        case .hemisphere: return "半球面"
        case .inverseHemisphere: return "反向半球面"
        case .curved: return "曲面"
        case .inverseCurved: return "反向曲面"
        }
    }
    // Positive values select the shape in Lines.metal. Negative values
    // reverse the interpolation while retaining the two source colors.
    var shaderCode: Float {
        switch self {
        case .linear: return 1
        case .cylinder: return 2
        case .inverseCylinder: return -2
        case .sphere: return 3
        case .inverseSphere: return -3
        case .hemisphere: return 4
        case .inverseHemisphere: return -4
        case .curved: return 5
        case .inverseCurved: return -5
        }
    }
}

enum IslandMode: Int, Codable, CaseIterable {
    case normal, outer, ignore

    var title: String {
        switch self {
        case .normal: return "交替"
        case .outer: return "仅外层"
        case .ignore: return "忽略孤岛"
        }
    }
}

struct HatchSpec: Codable, Equatable {
    var style = HatchStyle.lines
    var angle = 45.0
    var spacing = 5.0
    var pattern = "*BRICK\n0,0,0,0,5\n90,0,0,5,10,5,-5"
    var scale = 1.0
    var holes = [UInt64]()
    var firstRGB: UInt32?
    var lastRGB: UInt32?
    var colorIndex: Int? // R2000 DWG and text DXF, 256 means BYLAYER.

    // Optional for histories saved before gradient profiles were recorded.
    var gradientPreset: GradientPreset?
    var gradientShift: Double?
    var gradientTint: Double?
    var patternOrigin: HatchPoint?
    var islandMode: IslandMode? {
        didSet { if oldValue != islandMode { importedRoles = nil } }
    }
    var importedRoles: [UInt8]?
    var mode: IslandMode { islandMode ?? .normal }

    // Retain a supplied second stop on import. Regenerate it only when
    // the user adjusts the base color or moves the tint slider.
    static func tinted(_ rgb: UInt32,_ amount: Double) -> UInt32 {
        guard (0...1).contains(amount) else { return rgb }
        var value: UInt32 = 0
        for shift in [0,8,16] {
            let c = Double((rgb >> shift) & 255)
            let channel = amount < 0.5 ? c*amount*2 : c+(255-c)*(amount-0.5)*2
            value |= UInt32(channel.rounded()) << shift
        }
        return value
    }

    mutating func selectColor(_ index: Int,layerRGB: UInt32) {
        guard (1...256).contains(index) else { return }
        colorIndex = index
        firstRGB = index == 256 ? layerRGB : oc_aci_rgb(UInt32(index))
    }

    func samePattern(as other: HatchSpec) -> Bool {
        style == other.style && angle == other.angle && spacing == other.spacing &&
            pattern == other.pattern && scale == other.scale && patternOrigin == other.patternOrigin
    }

    func build(_ outer: Polyline, in paths: [UInt64:Polyline], originalRows: [HatchRow]? = nil) throws -> Hatch {
        guard outer.closed, angle.isFinite, spacing.isFinite, spacing > 0,
              Set(holes).count == holes.count, !holes.contains(outer.id) else { throw Hatch.invalid }
        var loops = [outer]
        for id in holes {
            guard let hole = paths[id], hole.closed, hole.z == outer.z else {
                throw CADFailure(reason:"填充需要闭合、同高的边界。请先删除相关填充或取消孔洞。")
            }
            loops.append(hole)
        }
        let a = angle * Double.pi / 180
        var rows = [HatchRow]()
        switch style {
        case .lines,.grid:
            for t in (style == .grid ? [a,a+Double.pi/2] : [a]) {
                rows.append(HatchRow(angle:t,offset:.init(-sin(t)*spacing,cos(t)*spacing)))
            }
        case .pat: rows = try originalRows ?? HatchRow.parse(pattern,scale:scale,rotation:a)
        default: break
        }
        if let origin = patternOrigin, originalRows == nil, !rows.isEmpty {
            guard origin.x.isFinite, origin.y.isFinite else { throw Hatch.invalid }
            for i in rows.indices { rows[i].origin += origin }
        }
        var hatch = try Hatch(layer:outer.layer,paths:loops,gradient:style == .gradient,angle:a,rows:rows,validateHoles:true,
                              preset:gradientPreset ?? .linear,shift:gradientShift ?? 0,
                              mode:mode,roles:importedRoles)
        hatch.followsLayer = colorIndex == 256 && style != .gradient
        hatch.firstRGB = firstRGB ?? (style == .gradient ? 0x19387a : 0x39b7a6)
        if style == .gradient, let tint = gradientTint {
            guard (0...1).contains(tint) else { throw Hatch.invalid }
            hatch.gradientTint = tint
            hatch.lastRGB = lastRGB ?? Self.tinted(hatch.firstRGB,tint)
        } else {
            hatch.lastRGB = style == .gradient ? (lastRGB ?? 0x2ecc99) : hatch.firstRGB
        }
        return hatch
    }
}

struct Hatch {
    static var invalid: CADFailure { CADFailure(reason:"请检查填充边界、孔洞、间距和图案参数。") }
    static var dense: CADFailure { CADFailure(reason:"填充过密或边界过复杂，请增大间距或简化边界。") }
    let layer: String
    let rows: [HatchRow]
    let islandMode: IslandMode
    let roles: [UInt8]
    var followsLayer = false
    var blockColorLayer: String?
    var original: ImportedFill?
    var block: Int?
    var vertexCount: Int { triangles.count+strokes.count }
    var bounds: [SIMD3<Double>]
    var triangles = [SIMD4<Double>]()
    let gradientPreset: GradientPreset?
    let gradientShift: Double
    var gradientTint: Double?
    // U stays in triangle.w. Store V separately so clipping and transformed
    // instances retain the original gradient frame rather than fitting anew.
    var gradientV = [Double]()
    var strokes = [SIMD3<Double>]()
    var area = 0.0
    var firstRGB: UInt32 = 0x19387a
    var lastRGB: UInt32 = 0x2ecc99

    // Triangulate and clip in definition space before applying the INSERT.
    // This also transforms pattern dashes and preserves gradient coordinates
    // under a reflection or a non-uniform scale.
    mutating func transform(_ m: simd_double3x3,z: Double? = nil) throws {
        let factor = abs(m.determinant)
        guard factor > 0, factor.isFinite, (factor*area).isFinite else { throw Self.invalid }
        func point(_ p: SIMD3<Double>) throws -> SIMD3<Double> {
            let q = m * SIMD3(p.x,p.y,1)
            let height = z ?? p.z
            guard q.x.isFinite, q.y.isFinite, height.isFinite else { throw Self.invalid }
            return SIMD3(q.x,q.y,height)
        }
        let a = bounds[0], b = bounds[1]
        let corners = try [a,b,SIMD3(a.x,b.y,a.z),SIMD3(b.x,a.y,b.z)].map(point)
        var low = corners[0], high = low
        for p in corners {
            low = simd_min(low,p)
            high = simd_max(high,p)
        }
        bounds = [low,high]
        area *= factor
        for i in triangles.indices {
            let v = triangles[i]
            let p = try point(.init(v.x,v.y,v.z))
            triangles[i] = SIMD4(p.x,p.y,p.z,v.w)
        }
        for i in strokes.indices { strokes[i] = try point(strokes[i]) }
    }

    // The fourth vertex component carries a tagged RGB value for fills.
    // Keep the sign convention used by the depth bias for lines vs. faces.
    func colorTag(_ fraction: Double, stroke: Bool = false) -> Float {
        let t = fraction.isFinite ? max(0,min(1,fraction)) : 0
        var packed: UInt32 = stroke ? 0x41000000 : 0xc1000000
        for shift in [0,8,16] {
            let a = Double((firstRGB >> shift) & 255)
            let b = Double((lastRGB >> shift) & 255)
            packed |= UInt32((a+(b-a)*t).rounded()) << shift
        }
        return Float(bitPattern:packed)
    }

    private static func depths(_ loops: [[OCVertexData]]) throws -> [UInt16] {
        let sizes = loops.map(\.count)
        let data = loops.flatMap { $0 }
        guard sizes.count <= 512, data.count <= 20000 else { throw dense }
        var depths = [UInt16](repeating:0,count:sizes.count)
        let audit = oc_audit_rings(data,data.count,sizes,sizes.count,&depths)
        func label(_ offset: Int) -> String {
            var index = offset
            for (i,n) in sizes.enumerated() {
                if index < n { return (i == 0 ? "外边界" : "内环 \(i)") + "第 \(index+1) 段" }
                index -= n
            }
            return "未知边界"
        }
        switch audit.status {
        case 1: return depths
        case 0: throw CADFailure(reason:"\(label(audit.first))与\(label(audit.second))相交、相切或重叠。")
        case -3: throw CADFailure(reason:"\(label(audit.first))位于外边界之外。")
        case -2: throw dense
        default: throw invalid
        }
    }

    private struct Edge {
        let a,b: HatchPoint
        func x(_ y: Double) -> Double { a.x+(b.x-a.x)*((y-a.y)/(b.y-a.y)) }
        func crosses(_ y: Double) -> Bool { (a.y <= y && b.y > y) || (b.y <= y && a.y > y) }
    }

    init(layer: String,paths: [Polyline],gradient: Bool,angle: Double,rows: [HatchRow],validateHoles: Bool = false,
         preset: GradientPreset = .linear, shift: Double = 0,
         mode: IslandMode = .normal, roles supplied: [UInt8]? = nil) throws {
        islandMode = mode
        gradientPreset = gradient ? preset : nil
        gradientShift = gradient ? shift : 0
        guard (0...1).contains(gradientShift) else { throw Self.invalid }
        self.layer = layer
        self.rows = rows
        guard let outer = paths.first, angle.isFinite else { throw Self.invalid }
        let z = outer.z
        var edges = [Edge]()
        var rings = [[Edge]]()
        for path in paths {
            guard path.closed, path.z == z else { throw Self.invalid }
            let segments = try path.geometry().edges
            let ring = segments.map { Edge(a:.init($0.a.x,$0.a.y),b:.init($0.b.x,$0.b.y)) }
            guard ring.count >= 3 else { throw Self.invalid }
            edges += ring
            rings.append(ring)
            guard edges.count <= 20000 else { throw Self.dense }
        }
        var depths = [UInt16]()
        if validateHoles {
            let analytic = paths.map { path in
                path.vertices.map { OCVertexData(x:$0.point.x,y:$0.point.y,bulge:$0.bulge,start:0,end:0) }
            }
            depths = try Self.depths(analytic)
            // Reject any preview whose display chords cut across a narrow gap
            // or change island nesting even though the exact curves are valid.
            if analytic.contains(where:{ $0.contains(where:{ $0.bulge != 0 }) }) {
                let chords = rings.map { ring in
                    ring.map { OCVertexData(x:$0.a.x,y:$0.a.y,bulge:0,start:0,end:0) }
                }
                guard (try? Self.depths(chords)) == depths else {
                    throw CADFailure(reason:"边界间距过小，预览无法保留圆弧的嵌套关系。")
                }
            }
        }
        // Keep every loop for export and reactors. Filter only the edges
        // used by scan conversion, pattern clipping and gradient bounds.
        var flags = [UInt8](repeating:0,count:rings.count)
        flags[0] = 1
        if mode != .normal {
            if let supplied {
                guard supplied.count == rings.count else { throw Self.invalid }
                flags = supplied
            } else if mode == .outer && rings.count > 1 {
                guard validateHoles, rings.count <= 512 else { throw Self.invalid }
                for i in rings.indices.dropFirst() {
                    if depths[i] == 1 { flags[i] = 16 }
                }
            }
            let mask: UInt8 = mode == .outer ? 17 : 1
            edges = rings.indices.filter { flags[$0] & mask != 0 }.flatMap { rings[$0] }
            guard !edges.isEmpty else { throw Self.invalid }
        }
        roles = flags
        let levels = Set(edges.map { $0.a.y }).sorted()
        guard levels.count >= 2, levels.count*edges.count <= 8000000 else { throw Self.dense }
        let xs = edges.map { $0.a.x }
        bounds = [.init(xs.min()!,levels[0],z),.init(xs.max()!,levels[levels.count-1],z)]
        let c = cos(angle), s = sin(angle)
        let dots = edges.map { $0.a.x*c+$0.a.y*s }
        let low = dots.min() ?? 0, span = max((dots.max() ?? 0)-low,1e-12)
        func vertex(_ x: Double,_ y: Double) -> SIMD4<Double> {
            let shade = gradient ? min(1,max(0,(x*c+y*s-low)/span)) : 0.45
            return .init(x,y,z,shade)
        }
        // Within a band between consecutive vertex heights each crossing edge
        // is linear. Even-odd pairs form trapezoids, including nested islands.
        for (bottom,top) in zip(levels,levels.dropFirst()) {
            let mid = bottom*0.5+top*0.5
            let hits = edges.filter { $0.crosses(mid) }.sorted { $0.x(mid)<$1.x(mid) }
            guard hits.count%2 == 0 else { throw Self.invalid }
            for i in stride(from:0,to:hits.count,by:2) {
                let left = hits[i], right = hits[i+1]
                area += (right.x(mid)-left.x(mid))*(top-bottom)
                if !rows.isEmpty { continue }
                let a = vertex(left.x(bottom),bottom), b = vertex(right.x(bottom),bottom)
                let d = vertex(left.x(top),top), e = vertex(right.x(top),top)
                triangles += [a,b,e,a,e,d]
                guard triangles.count <= 300000 else { throw Self.dense }
            }
        }
        guard area.isFinite, area > 0 else { throw Self.invalid }
        if gradient {
            let across = edges.map { $0.a.y*c-$0.a.x*s }
            let bottom = across.min() ?? 0
            let height = max((across.max() ?? 0)-bottom,1e-12)
            guard bottom.isFinite, height.isFinite, span.isFinite else { throw Self.invalid }
            gradientV = triangles.map { min(1,max(0,($0.y*c-$0.x*s-bottom)/height)) }
        }
        var budget = 8000000
        for row in rows {
            let u = HatchPoint(cos(row.angle),sin(row.angle)), v = HatchPoint(-u.y,u.x)
            func rotate(_ p: HatchPoint) -> HatchPoint { .init(p.x*u.x+p.y*u.y,p.x*v.x+p.y*v.y) }
            let step = rotate(row.offset)
            guard abs(step.y)>1e-12, step.x.isFinite, step.y.isFinite else { throw Self.invalid }
            let local = edges.map { Edge(a:rotate($0.a-row.origin),b:rotate($0.b-row.origin)) }
            let indices = local.map { $0.a.y/step.y }
            guard let start = indices.min(), let end = indices.max(), start.isFinite, end.isFinite,
                  abs(start)<1e14, abs(end)<1e14, end-start<100000 else { throw Self.dense }
            let period = row.dashes.reduce(0) { $0+abs($1) }
            guard row.dashes.isEmpty || (period > 0 && period.isFinite) else { throw Self.invalid }
            for j in Int(floor(start))...Int(ceil(end)) {
                budget -= edges.count
                guard budget >= 0 else { throw Self.dense }
                let y = Double(j)*step.y
                let hits = local.filter { $0.crosses(y) }.map { $0.x(y) }.sorted()
                guard hits.count%2 == 0 else { throw Self.invalid }
                func point(_ x: Double) -> SIMD3<Double> {
                    let p = row.origin + u*x + v*y
                    return .init(p.x,p.y,z)
                }
                for i in stride(from:0,to:hits.count,by:2) {
                    let a = hits[i], b = hits[i+1]
                    if row.dashes.isEmpty {
                        strokes += [point(a),point(b)]
                    } else {
                        let phase = Double(j)*step.x
                        var x = phase + floor((a-phase)/period)*period
                        guard x.isFinite else { throw Self.invalid }
                        while x < b {
                            let last = x
                            for dash in row.dashes {
                                budget -= 1
                                guard budget >= 0 else { throw Self.dense }
                                let stop = min(b,x+(dash == 0 ? period*0.015 : abs(dash)))
                                if dash >= 0 && stop > max(x,a) { strokes += [point(max(x,a)),point(stop)] }
                                x += abs(dash)
                            }
                            guard x > last && strokes.count <= 200000 else { throw Self.dense }
                        }
                    }
                    guard strokes.count <= 200000 else { throw Self.dense }
                }
            }
        }
    }
}

struct HatchChange: Codable {
    let boundary: UInt64
    let spec: HatchSpec?
    var boundaries: [Polyline]? = nil
}

struct ImportedFill: Identifiable {
    let id: UInt64
    let links: [UInt64]
    let outer: Polyline
    let loops: [UInt64:Polyline]
    let spec: HatchSpec
    var verifiedReactors = false
}

extension Drawing {
    func addHatch(_ h: Hatch) throws {
        let n = h.triangles.count + h.strokes.count
        guard n > 0, n <= 1000000-hatchVertices else { throw Hatch.dense }
        hatchVertices += n
        hatches.append(h)
    }

    func loadHatch(_ source: OCHatch,id: UInt64,layer: String,rgb: UInt32?,block: Int? = nil) throws {
        guard let points = source.points, id != 0, block != nil || importedFillIDs.insert(id).inserted else { throw Hatch.invalid }
        var paths = [Polyline]()
        var links = [UInt64]()
        for v in UnsafeBufferPointer(start:points,count:Int(source.vertices)) {
            let i = Int(v.loop)
            if i == paths.count {
                links.append(v.boundary)
                let key = i == 0 ? id : (id &+ UInt64(i))
                paths.append(Polyline(id:key,layer:layer,z:source.z,closed:true))
            }
            guard paths.indices.contains(i) else { throw Hatch.invalid }
            paths[i].vertices.append(PolyVertex(point:.init(v.x,v.y),bulge:v.bulge))
        }
        var rows = [HatchRow]()
        for row in UnsafeBufferPointer(start:source.pattern,count:Int(source.rows)) {
            let dashes = Array(UnsafeBufferPointer(start:row.dashes,count:Int(row.count)))
            rows.append(HatchRow(angle:row.angle,origin:.init(row.x,row.y),offset:.init(row.dx,row.dy),dashes:dashes))
        }
        var preset = GradientPreset.linear
        if source.gradient != 0 {
            guard let name = source.gradientName, let parsed = GradientPreset(rawValue:String(cString:name).uppercased()),
                  source.hasColors != 0, rows.isEmpty, (0...1).contains(source.gradientShift),
                  source.singleColor == 0 || (source.singleColor == 1 && (0...1).contains(source.gradientTint))
            else {
                omissions[layer+" · 不支持的渐变填充",default:0] += 1
                return
            }
            preset = parsed
        }
        guard let mode = IslandMode(rawValue:Int(source.islandMode)), paths.count <= 512 else { throw Hatch.invalid }
        let flags = mode == .normal || paths.count == 1 ? nil :
            source.roles.map { Array(UnsafeBufferPointer(start:$0,count:paths.count)) }
        var h = try Hatch(layer:layer,paths:paths,gradient:source.gradient != 0,angle:source.angle,rows:rows,
                          preset:preset,shift:source.gradientShift,mode:mode,roles:flags)
        if source.hasColors != 0 {
            h.firstRGB = source.firstRGB
            h.lastRGB = source.lastRGB
        } else if source.gradient == 0 {
            h.followsLayer = rgb == nil
            h.firstRGB = rgb ?? layerInfo[layer]?.rgb ?? 0x39b7a6
            h.lastRGB = h.firstRGB
        }
        if source.gradient != 0 && source.singleColor == 1 { h.gradientTint = source.gradientTint }
        if let block {
            let x = source.axisX, y = source.axisY, o = source.origin
            h.block = block
            if source.gradient == 0 { h.blockColorLayer = blockColors.source }
            try h.transform(.init(columns:(.init(x.x,x.y,0),.init(y.x,y.y,0),.init(o.x,o.y,1))),z:o.z)
            try addHatch(h)
            return
        }
        guard let outer = paths.first else { throw Hatch.invalid }
        var spec = HatchSpec(style:source.gradient != 0 ? .gradient : (rows.isEmpty ? .solid : .pat))
        if mode != .normal { spec.islandMode = mode; spec.importedRoles = flags }
        spec.angle = source.gradient == 0 ? 0 : source.angle * 180 / Double.pi
        if source.gradient != 0 {
            spec.gradientPreset = preset
            spec.gradientShift = source.gradientShift
            spec.gradientTint = h.gradientTint
        }
        if source.colorIndex != 0 { spec.colorIndex = Int(source.colorIndex) }
        spec.firstRGB = h.firstRGB
        spec.lastRGB = h.lastRGB
        if !rows.isEmpty { spec.pattern = rows.map { $0.definition }.joined(separator:"\n") }
        spec.holes = paths.dropFirst().map { $0.id }
        let loops = Dictionary(uniqueKeysWithValues:paths.map { ($0.id,$0) })
        h.original = ImportedFill(id:id,links:links,outer:outer,loops:loops,spec:spec,verifiedReactors:source.verifiedReactors != 0)
        try addHatch(h)
    }

    // A hatch uses its own loop IDs for previews. Only the source handles
    // refer to model-space entities. Do not substitute unrelated local IDs.
    private func linkedGeometry(_ source: ImportedFill) throws -> ImportedFill {
        var loops = source.loops
        for (key,link) in zip([source.id]+source.spec.holes,source.links) where link != 0 {
            if let before = baseCircles[link] {
                guard let after = circles[link], after.center.z == before.center.z else {
                    throw CADFailure(reason:"关联填充需要保留完整的圆形边界。")
                }
                if before != after {
                    guard let loop = loops[key], loop.z == before.center.z,
                          loop.vertices == before.boundary(id:key,layer:loop.layer).vertices else {
                        throw CADFailure(reason:"圆形填充与原始圆不一致，无法安全更新。")
                    }
                    loops[key] = after.boundary(id:key,layer:loop.layer)
                }
                continue
            }
            guard let before = basePolylines[link] else { continue }
            guard let after = polylines[link], after.closed, after.z == before.z else {
                throw CADFailure(reason:"关联填充需要保留闭合的原始边界。")
            }
            guard before.vertices != after.vertices else { continue }
            guard var loop = loops[key], before.closed, loop.z == before.z,
                  loop.vertices.count == before.vertices.count,
                  zip(loop.vertices,before.vertices).allSatisfy({ $0.point == $1.point && $0.bulge == $1.bulge }) else {
                throw CADFailure(reason:"原图填充与关联多段线的顶点不一致，无法安全更新。")
            }
            loop.vertices = after.vertices.map { PolyVertex(point:$0.point,bulge:$0.bulge) }
            loops[key] = loop
        }
        guard let outer = loops[source.id] else { throw Hatch.invalid }
        var spec = source.spec
        if loops != source.loops && spec.mode == .outer { spec.importedRoles = nil }
        return ImportedFill(id:source.id,links:source.links,outer:outer,loops:loops,spec:spec,verifiedReactors:source.verifiedReactors)
    }

    func rebuildHatches() throws {
        let instances = hatches.filter { $0.block != nil }
        hatches.removeAll()
        hatchVertices = 0
        var pending = hatchSpecs
        for fill in importedHatches {
            guard let original = fill.original else { throw Hatch.invalid }
            let source = try linkedGeometry(original)
            var current = fill
            if var spec = pending.removeValue(forKey:source.id) {
                if source.loops != original.loops && spec.mode == .outer { spec.importedRoles = nil }
                guard polylines[source.id] == nil, spec.holes == source.spec.holes else { throw Hatch.invalid }
                // Color-only DWG edits retain the original binary pattern offsets.
                let retain = original.spec.colorIndex != nil && spec.samePattern(as:original.spec)
                current = try spec.build(source.outer,in:source.loops,originalRows:retain ? fill.rows : nil)
            } else {
                if source.loops != original.loops {
                    let paths = try ([source.id]+source.spec.holes).map { key -> Polyline in
                        guard let path = source.loops[key] else { throw Hatch.invalid }
                        return path
                    }
                    current = try Hatch(layer:fill.layer,paths:paths,gradient:source.spec.style == .gradient,
                                        angle:source.spec.angle * .pi / 180,rows:fill.rows,validateHoles:true,
                                        preset:source.spec.gradientPreset ?? .linear,shift:source.spec.gradientShift ?? 0,
                                        mode:source.spec.mode,roles:source.spec.importedRoles)
                    current.gradientTint = fill.gradientTint
                    current.firstRGB = fill.firstRGB
                    current.lastRGB = fill.lastRGB
                    current.followsLayer = fill.followsLayer
                }
            }
            if current.followsLayer, let rgb = layerInfo[fill.layer]?.rgb {
                current.firstRGB = rgb
                current.lastRGB = rgb
            }
            current.original = source
            try addHatch(current)
        }
        let keys = Set(pending.keys).union(pending.values.flatMap { $0.holes })
        let paths = fillPaths(keys)
        for key in pending.keys.sorted() {
            guard let path = paths[key], path.closed, let spec = hatchSpecs[key] else {
                throw CADFailure(reason:"此操作将破坏填充边界，请先移除填充。")
            }
            var fill = try spec.build(path,in:paths)
            if fill.followsLayer, let rgb = layerInfo[path.layer]?.rgb {
                fill.firstRGB = rgb
                fill.lastRGB = rgb
            }
            try addHatch(fill)
        }
        for var fill in instances {
            if let name = fill.blockColorLayer ?? (fill.followsLayer ? fill.layer : nil), let rgb = layerInfo[name]?.rgb {
                fill.firstRGB = rgb
                fill.lastRGB = rgb
            }
            try addHatch(fill)
        }
    }
}
