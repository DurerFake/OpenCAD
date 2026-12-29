import Foundation
import simd

struct CADLabel: Equatable {
    let position: SIMD3<Double>
    let layer: String
    var text: String
    let height: Double
    let angle: Double
    var block: Int?
    var attachment: Int = 7
    var paperClip: PaperMask?
    var rgb: UInt32?
    var attributeTag: String?
    var attributeID: UInt64?
    var textID: UInt64?
    var mtextWidth: Double?
    var frame: TextFrame?
    var font: DrawingFont?
    var mtext: MTextInfo?
    var displayText: String { mtext?.layout?.plain ?? text }

    func matches(_ query: String) -> Bool {
        !query.isEmpty && (displayText.localizedCaseInsensitiveContains(query) ||
            attributeTag?.localizedCaseInsensitiveContains(query) == true)
    }

    var searchTitle: String {
        guard let tag = attributeTag else { return displayText }
        return tag + " · " + text
    }
}

struct CADCircle: Equatable {
    let center: SIMD3<Double>
    let radius: Double
}

struct Segment: Identifiable {
    let id: UInt64
    var layer: String
    let kind: String
    let a, b: SIMD3<Double>
    var block: Int?
    var rgb: UInt32?
    var conic: Conic?
}

struct Face: Equatable {
    let layer: String
    let a,b,c: SIMD3<Double>
    var block: Int?
    var rgb: UInt32?
    var paperLight: Double?
    var triangleIndex: UInt16 = 0
    var triangleCount: UInt16 = 1
}

final class Drawing {
    var fontReport = [FontUsage]()
    var strokeFonts = [UInt64:SHXFont]()
    var invalidFonts = Set<UInt64>()
    var invalidBigFonts = Set<UInt64>()
    var baseLayerInfo = [String:LayerInfo]()
    var layerInfo = [String:LayerInfo]()
    var invisibleCount = 0
    private var pendingConic: Conic?
    private var activeRGB: UInt32?
    private var activeLayer = "0"
    var base: [Segment] = []
    var lineIndex, faceIndex, curveIndex, vertexIndex: PickIndex?
    var vertexGroups = [VertexGroup]()
    var curves = [CircularFeature]() { didSet { curveIndex = nil } }
    var circles = [UInt64:CADCircle]()
    var arcs = [UInt64:CADArc]()
    var splines = [UInt64:CADSpline]()
    private(set) var hasBlockSplines = false

    func measurementSpline(_ line: Segment) -> CADSpline? {
        if let node = line.block {
            guard line.kind == "BLOCK_EDGE", blocks.indices.contains(node) else { return nil }
            return blocks[node].splines[line.id]
        }
        guard let spline = splines[line.id], line.kind == spline.segmentKind else { return nil }
        return spline
    }

    var baseSplines = [UInt64:CADSpline]()
    var baseArcs = [UInt64:CADArc]()
    var baseCircles = [UInt64:CADCircle]()
    var polylines: [UInt64:Polyline] = [:] {
        didSet {
            vertexIndex = nil
            if !vertexGroups.isEmpty { vertexGroups.removeAll() }
        }
    }
    var basePolylines: [UInt64:Polyline] = [:]
    var ribbons: [Face] = []
    var blockColors = BlockColors()
    var baseBlockHatches = [Hatch]()
    var importedHatches = [Hatch]()
    var hatches = [Hatch]()
    var hatchVertices = 0
    var hatchSpecs = [UInt64:HatchSpec]()
    var importedFillIDs = Set<UInt64>()
    private var ambiguousPolylines = Set<UInt64>()
    var baseLabels: [CADLabel] = []
    var baseFaces: [Face] = []
    var originalBlocks: [BlockInstance]?
    var blocks: [BlockInstance] = []
    private var activeBlock: Int?
    var history = History()
    var dimensions = [UInt64:[Int:DimensionStyle]]()
    var patterns: [UInt64:LinePattern] = [:]
    var owners: [UInt64:UInt64] = [:]
    var arrayRoots = [UInt64:UInt64]()
    var lines: [Segment] = [] { didSet { lineIndex = nil; curveIndex = nil } }
    var labels: [CADLabel] = []
    var faces: [Face] = [] { didSet { faceIndex = nil } }
    var omissions: [String: Int] = [:]
    var warning: Int32 = 0
    var layers: [String] = []
    var center = SIMD3<Double>.zero
    var extent = 1.0

    var layouts = [PaperLayout]()
    var windows = [PaperWindow]()
    var layoutID: UInt64 = 0

    private var legacyLayerPage: Int?
    private func layerName(_ raw: UnsafePointer<CChar>) -> String {
        guard let page = legacyLayerPage else { return String(validatingUTF8:raw) ?? "未知图层" }
        if let name = String(validatingUTF8:raw), name.utf8.allSatisfy({ $0 < 128 }) {
            return CADText.expand(name)
        }
        return CADText.decode(Data(bytes:raw,count:strlen(raw)),page:page) ?? "未知图层"
    }

    static func load(_ url: URL,layout: UInt64 = 0) throws -> Drawing {
        let d = Drawing()
        let ptr = Unmanaged.passUnretained(d).toOpaque()
        let dx = url.pathExtension.lowercased().hasPrefix("dxf")
        if !dx {
            let file = try FileHandle(forReadingFrom:url)
            defer { try? file.close() }
            if let header = try file.read(upToCount:21), header.count == 21,
               header.starts(with:Data("AC1015".utf8)) {
                d.legacyLayerPage = Int(header[19])+256*Int(header[20])
            }
        }
        d.layoutID = layout
        d.warning = oc_read_space(url.path, dx ? 1 : 0, ptr, { raw, id, type, layer, p, q in
            guard let raw, let type, let layer else { return }
            let result = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            let name = result.layerName(layer)
            let kind = String(cString: type)
            let curve = result.pendingConic
            result.pendingConic = nil
            guard let a = p?.pointee, let b = q?.pointee else {
                result.omissions[name + " · " + kind, default: 0] += 1
                return
            }
            result.lines.append(Segment(id: id, layer: name, kind: kind,
                                        a: .init(a.x,a.y,a.z), b: .init(b.x,b.y,b.z),block:result.activeBlock,rgb:result.activeRGB,conic:curve))
        }, { raw, id, layer, bytes, wide, origin, height, angle, attachment, attributeTag, codepage, independentText, boxWidth, frame in
            guard let raw, let bytes, let layer else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            let name = d.layerName(layer)
            func decode(_ p: UnsafeRawPointer) -> String? {
                if wide != 0 { return CADText.expand(String(decodingCString:p.assumingMemoryBound(to:UInt16.self),as:UTF16.self)) }
                let count = strlen(p.assumingMemoryBound(to:CChar.self))
                return CADText.decode(Data(bytes:p,count:count),page:Int(codepage))
            }
            let tag = attributeTag.flatMap(decode)
            guard let value = decode(bytes), attributeTag == nil || tag != nil, (origin.x + origin.y + origin.z + height + angle).isFinite else {
                d.omissions[name + " · 文字编码或位置异常",default:0] += 1
                return
            }
            let plain = boxWidth >= 0 ? MText.paragraphs(value) : value
            d.labels.append(CADLabel(position:.init(origin.x,origin.y,origin.z),layer:name,
                                     text:plain,height:height,angle:angle,block:d.activeBlock,attachment:Int(attachment),rgb:d.activeRGB,attributeTag:tag,attributeID:tag == nil || id == 0 ? nil : id,
                                     textID:independentText != 0 && id != 0 && d.activeBlock == nil && d.layoutID == 0 ? id : nil,
                                     mtextWidth:boxWidth >= 0 && boxWidth.isFinite ? boxWidth : nil,frame:TextFrame(frame),
                                     font:DrawingFont(frame,decode:decode),mtext:boxWidth >= 0 ? MTextInfo(frame) : nil))
        }, { raw,layer,a,b,c,index,count in
            guard let raw,let layer else { return }
            let scene = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            guard (a.x+a.y+a.z+b.x+b.y+b.z+c.x+c.y+c.z).isFinite else {
                scene.omissions["无效面片",default:0] += 1
                return
            }
            scene.faces.append(Face(layer:scene.layerName(layer),
                                    a:.init(a.x,a.y,a.z),b:.init(b.x,b.y,b.z),c:.init(c.x,c.y,c.z),block:scene.activeBlock,rgb:scene.activeRGB,
                                    triangleIndex:index,triangleCount:count))
        }, { raw,enter,ref,definition,origin,x,y in
            guard let raw else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            if enter != 0 {
                let instance = BlockInstance(parent:d.activeBlock,reference:ref,definition:definition,
                    basis:.init(columns:(.init(x.x,x.y,0),.init(y.x,y.y,0),.init(origin.x,origin.y,1))),layer:d.activeLayer)
                d.activeBlock = d.blocks.count
                d.blocks.append(instance)
            } else if let current = d.activeBlock {
                d.activeBlock = d.blocks[current].parent
            }
        }, { raw,id,layer,index,closed,p,k,start,end in
            guard let raw, let layer, id != 0 else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            guard !d.ambiguousPolylines.contains(id) else { return }
            if index == 0 && d.polylines[id] == nil {
                d.polylines[id] = Polyline(id:id,layer:d.layerName(layer),z:p.z,closed:closed != 0,rgb:d.activeRGB)
            }
            guard d.polylines[id]?.vertices.count == Int(index), index < 100000,
                  p.x.isFinite, p.y.isFinite, p.z.isFinite, k.isFinite, start.isFinite, end.isFinite else {
                d.ambiguousPolylines.insert(id)
                d.polylines.removeValue(forKey:id)
                d.omissions["多段线不可编辑",default:0] += 1
                return
            }
            d.polylines[id]?.vertices.append(PolyVertex(point:.init(p.x,p.y),bulge:k,start:start,end:end))
        }, { raw,id,layer,value in
            guard let raw, let layer, let value else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            let name = d.layerName(layer)
            do { try d.loadHatch(value.pointee,id:id,layer:name,rgb:d.activeRGB,block:d.activeBlock) }
            catch { d.omissions[name+" · HATCH",default:0] += 1 }
        }, { raw,layer,layerRGB,rgb,flags,source in
            guard let raw,let layer else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            let name = d.layerName(layer)
            d.blockColors.begin(source.map { d.layerName($0) },lines:d.lines.count,
                                labels:d.labels.count,faces:d.faces.count)
            d.activeLayer = name
            d.activeRGB = flags&16 == 0 ? rgb : nil
            d.layerInfo[name] = LayerInfo(rgb:layerRGB,off:flags&1 != 0,frozen:flags&2 != 0,locked:flags&4 != 0)
            if flags&8 != 0 { d.invisibleCount += 1 }
        }, { raw,id,center,radius in
            guard let raw, id != 0 else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            d.circles[id] = CADCircle(center:.init(center.x,center.y,center.z),radius:radius)
        }, { raw,id,center,radius,start,end in
            guard let raw, id != 0 else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            d.arcs[id] = try? CADArc(center:.init(center.x,center.y,center.z),radius:radius,start:start,end:end)
        }, { raw,_,center,u,v,start,sweep,edges in
            guard let raw else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            d.pendingConic = Conic(center:.init(center.x,center.y,center.z),u:.init(u.x,u.y,0),
                                   v:.init(v.x,v.y,0),start:start,sweep:sweep,edges:Int(edges))
        }, layout, { raw,id,bytes,wide,order in
            guard let raw else { return }
            let scene = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            let name = bytes.flatMap { p -> String? in
                if wide != 0 { return String(decodingCString:p.assumingMemoryBound(to:UInt16.self),as:UTF16.self) }
                return String(validatingUTF8:p.assumingMemoryBound(to:CChar.self))
            }
            scene.layouts.append(PaperLayout(id:id,name:name ?? "布局 #"+String(id,radix:16),order:order))
        }, { raw,window,names,count in
            guard let raw,let window else { return }
            let scene = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            var frozen = Set<String>()
            for i in 0..<Int(count) {
                guard let name = names?[i], let decoded = String(validatingUTF8:name) else {
                    scene.omissions["视口冻结图层名称无效",default:0] += 1
                    return
                }
                frozen.insert(decoded)
            }
            scene.windows.append(PaperWindow(value:window.pointee,frozen:frozen))
        }, { raw,id,layer,data in
            guard let raw, let layer, let native = data?.pointee,
                  let pts = native.controls, let knots = native.knots else { return }
            let scene = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            let n = Int(native.count), degree = Int(native.degree)
            let controls = (0..<n).map { i -> SIMD3<Double> in
                let p = pts[i]
                return SIMD3(p.x,p.y,p.z)
            }
            let curve = CADSpline(id:id,layer:scene.layerName(layer),
                                  degree:degree,controls:controls,
                                  knots:Array(UnsafeBufferPointer(start:knots,count:n+degree+1)),
                                  weights:native.weights.map { Array(UnsafeBufferPointer(start:$0,count:n)) },
                                  topology:native.topology == 0 ? nil : Int(native.topology))
            guard (try? curve.validate()) != nil else { return }
            if let node = scene.activeBlock { scene.blocks[node].splines[id] = curve }
            else { scene.splines[id] = curve }
        })
        d.blockColors.begin(nil,lines:d.lines.count,labels:d.labels.count,faces:d.faces.count)
        d.layouts.sort { ($0.order,$0.id) < ($1.order,$1.id) }
        guard d.warning >= 0 else {
            if layout != 0 { throw CADFailure(reason:"无法读取此布局或超出预览容量。") }
            throw CADFailure(reason: d.warning == -3 ? "图纸超过当前预览容量。" : "无法读取模型空间，请检查图纸格式。")
        }
        d.baseLayerInfo = d.layerInfo
        d.importedHatches = d.hatches.filter { $0.block == nil }
        d.baseBlockHatches = d.hatches.filter { $0.block != nil }
        d.hatches = d.importedHatches + d.baseBlockHatches
        d.refreshLayers()
        d.base = d.lines
        d.baseCircles = d.circles
        d.baseSplines = d.splines
        d.baseArcs = d.arcs
        d.basePolylines = d.polylines
        d.refreshWidths()
        d.baseLabels = d.labels
        d.baseFaces = d.faces
        d.applyFonts([:])
        d.fit()
        return d
    }
    func refreshLayers() {
        var names = Set(lines.map { $0.layer })
        names.formUnion(labels.map { $0.layer })
        names.formUnion(faces.map { $0.layer })
        names.formUnion(hatches.map { $0.layer })
        names.formUnion(blocks.map { $0.layer })
        names.formUnion(layerInfo.keys)
        names.formUnion(history.done.compactMap { $0.properties?.layer })
        layers = names.sorted()
    }
    func fit(buildIndices: Bool = true) {
        hasBlockSplines = blocks.contains { !$0.splines.isEmpty }
        if buildIndices {
            indexCurves()
            buildPickIndices()
        }
        let d = self
        let surface = d.faces.first?.a ?? d.ribbons.first?.a
        let initial = d.lines.first?.a ?? d.labels.first?.position ?? surface
        if let start = initial ?? hatches.first?.bounds.first {
            var low = start, high = start
            for hatch in hatches {
                for p in hatch.bounds {
                    for i in 0..<3 { low[i] = min(low[i],p[i]); high[i] = max(high[i],p[i]) }
                }
            }
            for line in d.lines {
                for i in 0..<3 {
                    low[i] = min(low[i],line.a[i],line.b[i])
                    high[i] = max(high[i],line.a[i],line.b[i])
                }
            }
            for face in [faces,ribbons].joined() {
                for i in 0..<3 {
                    low[i] = min(low[i],face.a[i],face.b[i],face.c[i])
                    high[i] = max(high[i],face.a[i],face.b[i],face.c[i])
                }
            }
            for label in labels {
                for corner in SingleLine(label)?.corners ?? [label.position] {
                    for i in 0..<3 {
                        low[i] = min(low[i],corner[i])
                        high[i] = max(high[i],corner[i])
                    }
                }
            }
            d.center = low * 0.5 + high * 0.5
            let span = high - low
            d.extent = max(span.x,span.y,span.z,1e-9)
        }
    }
}
struct CADFailure: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}
