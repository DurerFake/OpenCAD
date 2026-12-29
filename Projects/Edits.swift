import Foundation

enum LineTool: String, CaseIterable, Codable {
    case move = "MOVE", copy = "COPY", erase = "ERASE", rotate = "ROTATE", scale = "SCALE", offset = "OFFSET", mirror = "MIRROR"
    case lengthen = "LENGTHEN"
    var title: String {
        switch self {
        case .lengthen: return "调整长度"
        case .move: return "移动"
        case .copy: return "复制"
        case .erase: return "删除"
        case .rotate: return "旋转"
        case .scale: return "缩放"
        case .offset: return "偏移"
        case .mirror: return "镜像"
        }
    }
}

struct Edit: Codable {
    let id: UInt64
    let x: Double
    let y: Double
    var removal: [UInt64]?
    init(removing ids: [UInt64]) {
        id = ids.first ?? 0
        removal = ids
        x = 0
        y = 0
    }
    var group: GroupTransform?
    init(primary: UInt64,group: GroupTransform) {
        id = primary
        self.group = group
        x = 0
        y = 0
    }
    var textChanges: [TextChange]?
    init(textChanges: [TextChange]) {
        self.textChanges = textChanges
        id = textChanges.first?.id ?? 0
        x = 0
        y = 0
    }
    var attribute: AttributeChange?
    init(attribute: AttributeChange) {
        self.attribute = attribute
        id = attribute.id
        x = 0
        y = 0
    }
    var curve: CurveEdit?
    init(curve: CurveEdit) {
        self.curve = curve
        id = curve.id
        x = 0
        y = 0
    }
    var properties: PropertyChange?
    init(properties: PropertyChange) {
        self.properties = properties
        id = properties.object ?? 0
        x = 0
        y = 0
    }
    var primitive: Primitive?
    var cut: CurveCut?
    var pair: LinePair?
    var lengthChange: LengthChange?
    var tool: LineTool?
    var duplicate: UInt64?
    var pattern: LinePattern?
    var patternMove: GroupTransform?
    var blockEdit: BlockEdit?
    var spline: CADSpline?
    var replacesSpline: Bool?
    init(spline: CADSpline, replacingOriginal: Bool = false) {
        replacesSpline = replacingOriginal
        id = spline.id
        self.spline = spline
        x = 0
        y = 0
    }
    var poly: PolyChange?
    var hatch: HatchChange?
    var dimension: DimensionChange?
    init(dimension: DimensionChange) {
        self.dimension = dimension
        id = dimension.line
        x = 0
        y = 0
    }
    init(hatch: HatchChange) {
        id = hatch.boundary
        self.hatch = hatch
        x = 0
        y = 0
    }
    init(poly: PolyChange) {
        id = poly.add.first?.id ?? poly.remove.first ?? 0
        self.poly = poly
        x = 0
        y = 0
    }

    init(block: BlockEdit) {
        id = block.definition
        blockEdit = block
        x = 0
        y = 0
    }

    init(source: UInt64, pattern: LinePattern) {
        id = source
        self.pattern = pattern
        x = 0
        y = 0
    }
    init(cut: CurveCut) {
        self.cut = cut
        id = cut.first
        x = 0
        y = 0
    }
    init(pair: LinePair) {
        self.pair = pair
        id = UInt64.random(in:(1 << 63)...UInt64.max)
        x = 0
        y = 0
    }

    init(create shape: Primitive) {
        id = UInt64.random(in: (1 << 63)...UInt64.max)
        x = 0
        y = 0
        primitive = shape
    }

    init(id: UInt64, command: String) throws {
        let tokens = command.uppercased().split(whereSeparator: { $0.isWhitespace })
        guard let word = tokens.first, let operation = LineTool(rawValue:String(word)),
              tokens.count == (operation == .lengthen ? 4 : operation == .erase ? 1 : 2) else {
            throw CADFailure(reason:"命令格式无效")
        }
        self.id = id
        tool = operation
        if operation == .lengthen {
            let request = try LengthChange(command)
            guard !request.mode.angular else { throw LengthChange.invalid }
            lengthChange = request
            x = 0
            y = 0
            return
        }
        if [.copy,.offset,.mirror].contains(operation) {
            duplicate = UInt64.random(in: (1 << 63)...UInt64.max)
        }
        if operation == .erase { x = 0; y = 0; return }
        if operation == .mirror {
            guard tokens[1] == "X" || tokens[1] == "Y" else { throw CADFailure(reason:"请选择 X 或 Y 轴") }
            x = tokens[1] == "X" ? 1 : -1
            y = 0
            return
        }
        if [.rotate,.scale,.offset].contains(operation) {
            guard let value = Double(tokens[1]), value.isFinite, value != 0, operation != .scale || value > 0 else {
                throw CADFailure(reason:"参数无效")
            }
            x = value
            y = 0
            return
        }
        guard tokens[1].first == "@" else { throw CADFailure(reason:"相对位移需以 @ 开头") }
        let xy = tokens[1].dropFirst().split(separator:",",omittingEmptySubsequences:false)
        guard xy.count == 2, let dx = Double(xy[0]), let dy = Double(xy[1]),
              dx.isFinite, dy.isFinite, dx != 0 || dy != 0 else {
            throw CADFailure(reason:"位移必须是两个有效数字，且不能同时为零")
        }
        x = dx
        y = dy
    }

    func apply(to lines: inout [Segment]) throws {
        guard spline == nil, textChanges == nil, attribute == nil, cut == nil, removal == nil, group == nil, curve == nil, properties == nil, pattern == nil, blockEdit == nil, poly == nil, hatch == nil, dimension == nil else { throw CADFailure(reason:"请在项目中重放复合编辑。") }
        if let pair { try pair.apply(to:&lines,newID:id); return }
        if let primitive {
            guard !lines.contains(where:{ $0.id == id }) else {
                throw CADFailure(reason:"图元编号重复")
            }
            lines.append(contentsOf:primitive.segments(id:id))
            return
        }
        let found = lines.indices.filter { lines[$0].id == id }
        guard id != 0, found.count == 1, let i = found.first, lines[i].kind == "LINE" else {
            throw CADFailure(reason:"无法唯一识别原始直线")
        }
        let old = lines[i]
        guard old.a.z == old.b.z else { throw CADFailure(reason:"仅支持二维直线") }
        if tool == .erase { lines.remove(at:i); return }
        var a = OCPoint(x:old.a.x,y:old.a.y,z:old.a.z)
        var b = OCPoint(x:old.b.x,y:old.b.y,z:old.b.z)
        let dx = b.x-a.x, dy = b.y-a.y
        let length = hypot(dx,dy)
        let invalid = CADFailure(reason:"直线变换无效")
        guard length > 0 && length.isFinite else { throw invalid }
        switch tool ?? .move {
        case .lengthen:
            guard let request = lengthChange, old.block == nil, duplicate == nil else { throw invalid }
            let goal = try request.target(length)
            let tx = dx/length*goal, ty = dy/length*goal
            if request.start { a.x = b.x-tx; a.y = b.y-ty }
            else { b.x = a.x+tx; b.y = a.y+ty }
            guard abs(hypot(b.x-a.x,b.y-a.y)-goal) <= goal*1e-8 else { throw invalid }
        case .move,.copy:
            guard oc_move_line(&a,&b,x,y) == 1 else { throw invalid }
        case .offset:
            guard oc_move_line(&a,&b,-dy/length*x,dx/length*x) == 1 else { throw invalid }
        case .rotate:
            let degrees = x.truncatingRemainder(dividingBy:360)
            switch degrees {
            case 90,-270: b.x = a.x-dy; b.y = a.y+dx
            case -90,270: b.x = a.x+dy; b.y = a.y-dx
            case 180,-180: b.x = a.x-dx; b.y = a.y-dy
            default:
                let t = degrees * .pi / 180
                b.x = a.x + dx*cos(t) - dy*sin(t)
                b.y = a.y + dx*sin(t) + dy*cos(t)
            }
        case .scale: b.x = a.x+dx*x; b.y = a.y+dy*x
        case .mirror: b.x = a.x+dx*x; b.y = a.y-dy*x
        case .erase: return
        }
        guard b.x.isFinite && b.y.isFinite && (b.x != a.x || b.y != a.y) else { throw invalid }
        let updated = Segment(id:duplicate ?? id,layer:old.layer,kind:old.kind,a:.init(a.x,a.y,a.z),b:.init(b.x,b.y,b.z),rgb:old.rgb)
        if let duplicate {
            guard !lines.contains(where:{ $0.id == duplicate }) else { throw invalid }
            lines.append(updated)
        } else { lines[i] = updated }
    }
}

struct History: Codable {
    var done: [Edit] = []
    var redo: [Edit] = []
}

extension Drawing {
    func replay(_ next: History) throws -> Drawing {
        let d = Drawing()
        d.layouts = layouts
        d.layoutID = layoutID
        d.base = base
        d.baseSplines = baseSplines
        d.splines = baseSplines
        d.arcs = baseArcs
        d.baseArcs = baseArcs
        d.baseCircles = baseCircles
        d.circles = baseCircles
        d.baseLayerInfo = baseLayerInfo
        d.layerInfo = baseLayerInfo
        d.invisibleCount = invisibleCount
        d.lines = base
        d.basePolylines = basePolylines
        d.importedHatches = importedHatches
        d.baseBlockHatches = baseBlockHatches
        d.hatches = baseBlockHatches
        d.hatchVertices = baseBlockHatches.reduce(0) { $0 + $1.vertexCount }
        d.polylines = basePolylines
        d.history = next
        d.layers = layers
        d.originalBlocks = originalBlocks ?? blocks
        d.blocks = originalBlocks ?? blocks
        d.baseLabels = baseLabels
        d.baseFaces = baseFaces
        d.labels = baseLabels
        d.faces = blocks.isEmpty ? faces : baseFaces
        d.blockColors = blockColors
        blockColors.resolve(next,in:d)
        d.omissions = omissions
        d.warning = warning
        var pending = [BlockEdit]()
        for edit in next.actions {
            if let cut = edit.cut {
                try cut.apply(to:d)
            } else if let removal = edit.removal {
                try d.erase(removal)
            } else if let group = edit.group {
                try group.apply(to:d)
            } else if let change = edit.blockEdit {
                pending.append(change)
            } else if let changes = edit.textChanges {
                try TextChange.apply(changes,to:d)
            } else if let attribute = edit.attribute {
                try attribute.apply(d)
            } else if let curve = edit.curve {
                try curve.apply(to:d)
            } else if let change = edit.properties {
                try d.applyProperties(change)
            } else if let dimension = edit.dimension {
                try d.applyDimension(dimension)
            } else if let hatch = edit.hatch {
                d.hatchSpecs[hatch.boundary] = hatch.spec
            } else if let spline = edit.spline {
                try d.applySpline(spline,replacingOriginal:edit.replacesSpline == true)
            } else if let poly = edit.poly {
                try d.replacePolylines(poly)
            } else if let pair = edit.pair {
                if let arc = try pair.apply(to:&d.lines,newID:edit.id) { d.arcs[edit.id] = arc }
            } else if let shape = edit.primitive, shape.kind == .arc {
                guard let arc = shape.arc else { throw CADArc.invalid }
                try edit.apply(to:&d.lines)
                d.arcs[edit.id] = arc
            } else if let shape = edit.primitive, shape.kind == .circle {
                try edit.apply(to:&d.lines)
                d.circles[edit.id] = CADCircle(center:.init(shape.first.x,shape.first.y,0),radius:shape.radius)
            } else if let shape = edit.primitive, shape.kind == .rectangle {
                let vertices = shape.segments(id:edit.id).map { PolyVertex(point:.init($0.a.x,$0.a.y)) }
                let rect = Polyline(id:edit.id,layer:shape.layer,closed:true,vertices:vertices)
                try d.replacePolylines(PolyChange(remove:[],add:[rect]))
            } else if let pattern = edit.pattern {
                if pattern.linked { d.patterns[edit.id] = pattern }
                else {
                    d.patterns.removeValue(forKey:edit.id)
                    // Freeze ordinary copies at creation, before later instance edits.
                    if !pending.isEmpty {
                        try d.applyBlocks(pending)
                        pending.removeAll()
                    }
                    try d.materialize(pattern,source:edit.id)
                }
            } else { try edit.apply(to:&d.lines) }
        }
        try d.applyBlocks(pending)
        for id in d.patterns.keys.sorted() {
            if let pattern = d.patterns[id] { try d.materialize(pattern,source:id) }
        }
        try d.rebuildHatches()
        try d.rebuildDimensions()
        d.refreshLayers()
        d.refreshWidths()
        d.invalidFonts = invalidFonts
        d.invalidBigFonts = invalidBigFonts
        d.applyFonts(strokeFonts)
        d.fit()
        return d
    }
}

extension Library {
    func save(_ next: History, item: Project, source: Drawing) throws -> Drawing {
        for edit in next.done.dropFirst(source.history.done.count) { try source.checkLayers(edit) }
        let d = try source.replay(next)
        let data = try JSONEncoder().encode(next)
        try store(data, for:item.id)
        return d
    }
}
