import Foundation
import simd
import SwiftUI
import UniformTypeIdentifiers

struct CADCopy: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var bytes: Data
    private(set) var isOriginal = false
    init(_ bytes: Data,original: Bool = false) { self.bytes = bytes; isOriginal = original }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CADFailure(reason:"无法读取副本")
        }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents:bytes)
    }
}

enum DXFPatch {
    // Patch numeric geometry or convert a plain circle into an arc. Never rewrite opaque
    // records, encodings, object references, or section boundaries.
    static func update(_ input: Data, lines: [UInt64:Segment], curves: [UInt64:CurveEdit] = [:]) throws -> Data {
        let failure = CADFailure(reason:"无法确认 DXF 记录的完整性，未生成副本。")
        guard !lines.isEmpty || !curves.isEmpty, !input.contains(0) else { throw failure }
        var index = input.startIndex
        func field() -> Range<Int>? {
            guard index < input.endIndex else { return nil }
            let start = index
            guard let eol = input[index...].firstIndex(of:10) else {
                index = input.endIndex
                return start..<index
            }
            index = eol+1
            return start..<(eol>start && input[eol-1]==13 ? eol-1 : eol)
        }
        func token(_ r: Range<Int>) -> String {
            String(decoding:input[r],as:UTF8.self).trimmingCharacters(in:.whitespaces)
        }
        var inModel = false, section = false, active = false
        var record = "", protected = false
        var matches = Set<UInt64>()
        var entity: [Int:Range<Int>] = [:]
        var edits: [(Range<Int>,String)] = []
        var typeRange: Range<Int>?
        var tags = [Int]()
        var classes = [String]()
        func flush(_ end: Int) throws {
            guard active, let h = entity[5], let id = UInt64(token(h),radix:16) else { return }
            var values: [(Int,Double)]
            if let line = lines[id], record == "LINE" {
                values = [(10,line.a.x),(20,line.a.y),(11,line.b.x),(21,line.b.y)]
            } else if let c = curves[id], record == "CIRCLE", let angles = c.angles {
                guard !protected, let typeRange, classes == ["AcDbEntity","AcDbCircle"],
                      tags == [5,330,100,8,100,10,20,30,40], angles.x.isFinite, angles.y.isFinite,
                      end > input.startIndex+1, input[end-1] == 10 else { throw failure }
                let nl = input[end-2] == 13 ? "\r\n" : "\n"
                let fields = ["100","AcDbArc"," 50",String(angles.x*180 / .pi)," 51",String(angles.y*180 / .pi)]
                edits.append((typeRange,"ARC"))
                edits.append((end..<end,fields.joined(separator:nl)+nl))
                values = [(10,c.center.x),(20,c.center.y),(40,c.radius)]
            } else if let c = curves[id], record == (c.angles == nil ? "CIRCLE" : "ARC") {
                guard !protected else { throw failure }
                values = [(10,c.center.x),(20,c.center.y),(40,c.radius)]
                if let a = c.angles { values += [(50,a.x*180 / .pi),(51,a.y*180 / .pi)] }
            } else { return }
            guard matches.insert(id).inserted else { throw failure }
            for (group,value) in values {
                guard let range = entity[group], value.isFinite,
                      let old = Double(token(range)), old.isFinite else { throw failure }
                if old != value { edits.append((range,String(value))) }
            }
        }
        while let raw = field() {
            guard let group = Int(token(raw)), let value = field() else { throw failure }
            if active && record == "CIRCLE" && group != 0 && tags.count < 10 {
                tags.append(group)
                if group == 100 { classes.append(token(value)) }
            }
            if group == 0 {
                try flush(raw.lowerBound)
                typeRange = value
                tags.removeAll(keepingCapacity:true)
                classes.removeAll(keepingCapacity:true)
                entity.removeAll(keepingCapacity:true)
                let kind = token(value)
                section = kind == "SECTION"
                if kind == "ENDSEC" { inModel = false }
                record = kind
                protected = false
                active = inModel && (kind == "LINE" || (!curves.isEmpty && (kind == "ARC" || kind == "CIRCLE")))
            } else if section && group == 2 {
                inModel = token(value) == "ENTITIES"
                section = false
            } else if !curves.isEmpty && ((320...369).contains(group) || (390...399).contains(group) || [480,481,1005].contains(group)) {
                if let ref = UInt64(token(value),radix:16), curves[ref] != nil { throw failure }
            } else if active && (group == 102 || group == 1001 || group == 67) {
                protected = true
            } else if active && [5,10,20,11,21,40,50,51].contains(group) {
                guard entity.updateValue(value,forKey:group) == nil else { throw failure }
            }
        }
        try flush(input.endIndex)
        guard matches == Set(lines.keys).union(curves.keys) else { throw failure }
        var output = Data()
        var cursor = input.startIndex
        for (range,value) in edits.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
            guard range.lowerBound >= cursor else { throw failure }
            output.append(input[cursor..<range.lowerBound])
            output.append(contentsOf:value.utf8)
            cursor = range.upperBound
        }
        output.append(input[cursor...])
        return output
    }
}

enum DWGLinePatch {
    static func apply(_ original: Data, source: URL, changed: [UInt64:Segment], curves: [UInt64:CurveEdit] = [:],
                      additions: [OCAddition] = [], first: UnsafeMutablePointer<UInt32>? = nil) throws -> Data {
        guard original.starts(with:Data("AC1015".utf8)) else {
            throw CADFailure(reason:"图元修改写回仅支持 R2000 系列 DWG（AC1015）。已保留本地修改。")
        }
        let updates = changed.values.sorted { $0.id < $1.id }.map { line in
            OCLineUpdate(handle:line.id,a:OCPoint(x:line.a.x,y:line.a.y,z:line.a.z),
                         b:OCPoint(x:line.b.x,y:line.b.y,z:line.b.z))
        }
        let curveUpdates = curves.values.sorted { $0.id < $1.id }.map { $0.native }
        var output = original
        let result: Int32 = additions.isEmpty ? output.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) -> Int32 in
            updates.withUnsafeBufferPointer { lines in
                curveUpdates.withUnsafeBufferPointer { values in
                    oc_patch_geometry(source.path,buffer.bindMemory(to:UInt8.self).baseAddress,
                                      buffer.count,lines.baseAddress,lines.count,values.baseAddress,values.count)
                }
            }
        } : 4
        switch result {
        case 0: return output
        case 3: throw CADFailure(reason:"DWG 含尺寸、填充或关联对象，已阻止修改导出。")
        case 4:
            // The fixed-size attempt can have partially patched its private
            // buffer. Repack only from the untouched original snapshot.
            output = Data()
            var storage: UnsafeMutablePointer<UInt8>?
            var length = 0
            let status = original.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> Int32 in
                updates.withUnsafeBufferPointer { lines in
                    curveUpdates.withUnsafeBufferPointer { values in
                        additions.withUnsafeBufferPointer { items in
                            oc_append_dwg(source.path,buffer.bindMemory(to:UInt8.self).baseAddress,
                                          buffer.count,lines.baseAddress,lines.count,values.baseAddress,values.count,
                                          items.baseAddress,items.count,first,&storage,&length)
                        }
                    }
                }
            }
            guard status == 0, let storage else {
                throw CADFailure(reason:"图元附加属性或 DWG 索引布局无法安全重写，已保留本地修改。")
            }
            return Data(bytesNoCopy:storage,count:length,deallocator:.free)
        default: throw CADFailure(reason:"无法验证 DWG 编码和完整性，未生成副本。")
        }
    }
}

extension Project {
    var copyExtension: String {
        let ext = url.pathExtension.lowercased()
        return ext == "dxfb" ? "dxf" : ext
    }
}

extension Library {
    func originalCopy(_ project: Project) throws -> CADCopy {
        CADCopy(try Data(contentsOf:project.url),original:true)
    }

    func export(_ project: Project, scene: Drawing, target: String, snapshotDimensions: Bool = false,
                snapshotArrays: Bool = false) throws -> CADCopy {
        guard scene.layoutID == 0 else { throw CADFailure(reason:"布局仅供查看。请回到模型空间导出。") }
        let ext = project.url.pathExtension.lowercased()
        guard project.copyExtension == target else {
            throw CADFailure(reason:"跨格式转换尚未通过对象完整性验证，已阻止导出。")
        }
        if scene.history.done.isEmpty { return try originalCopy(project) }
        let original = try Data(contentsOf:project.url)
        guard (ext == "dxf" || ext == "dwg"), scene.warning == 0 else {
            throw CADFailure(reason:"文件有解析警告或格式不支持修改导出，已保留本机工作副本。")
        }
        let actions = try scene.copyActions(snapshotArrays:snapshotArrays)
        var texts = [UInt64:TextChange]()
        var attributes = [UInt64:AttributeChange]()
        var memberOwners = [UInt64:UInt64]()
        var dwgTransforms = [UInt64:simd_double3x3]()
        var definitions = DXFDefinitions()
        var inserts = [UInt64:BlockInstance]()
        var changed: [UInt64:Segment] = [:]
        var curves = [UInt64:CurveEdit]()
        var parents: [UInt64:UInt64] = [:]
        var shapes: [UInt64:Polyline] = [:]
        var created = Set<UInt64>()
        let unsupported = CADFailure(reason:"当前格式无法安全写入此类图元，修改仍保存在本机。")
        func copy(_ id: UInt64, from source: UInt64) {
            if created.contains(source) { created.insert(id) }
            else { parents[id] = parents[source] ?? source }
        }
        // Compute the final absence set before resolving earlier edits. A moved
        // then erased entity has no final coordinates to write. Copies still
        // need the original source record until DXFAppend has validated it.
        var gone = Set(actions.flatMap { $0.erasedIDs })
        for edit in actions {
            if let poly = edit.poly {
                for id in poly.remove where scene.polylines[id] == nil { gone.insert(id) }
            }
        }
        var removals = [UInt64:String]()
        if !gone.isEmpty {
            guard !scene.lines.contains(where:{ gone.contains($0.id) && $0.block == nil }) else { throw DXFErase.invalid }
            for edge in scene.base where gone.contains(edge.id) {
                let kind = scene.basePolylines[edge.id] != nil ? "LWPOLYLINE" :
                    (scene.baseSplines[edge.id] != nil ? "SPLINE" : edge.kind)
                guard edge.block == nil, ["LINE","CIRCLE","ARC","LWPOLYLINE","SPLINE"].contains(kind),
                      removals[edge.id] == nil || (kind != "LINE" && removals[edge.id] == kind) else { throw DXFErase.invalid }
                removals[edge.id] = kind
            }
            if !removals.isEmpty {
                guard scene.omissions.isEmpty, scene.invisibleCount == 0 else {
                    throw CADFailure(reason:"图纸存在未识别或不可见对象，无法安全写回删除操作。")
                }
            }
        }
        var properties = actions.compactMap { $0.properties }
        properties.removeAll { change in change.object.map(gone.contains) ?? false }
        let grouped = Set(actions.compactMap { $0.group }.flatMap { $0.ids })
        let finalObjects: [UInt64:Segment] = grouped.isEmpty ? [:] : scene.arrayObjects(grouped)
        for edit in actions {
            if !edit.erasedIDs.isEmpty {
                for id in edit.erasedIDs {
                    if created.remove(id) != nil || parents.removeValue(forKey:id) != nil { continue }
                    guard removals[id] != nil else { throw unsupported }
                }
                continue
            }
            if let group = edit.group {
                for id in group.ids where !gone.contains(id) && !created.contains(id) && parents[id] == nil {
                    guard let source = finalObjects[id], source.block == nil else { throw unsupported }
                    if scene.baseSplines[id] != nil, scene.splines[id] != nil { continue }
                    if let path = scene.polylines[id] { shapes[id] = path }
                    else if let curve = CurveEdit(in:scene,id:id) { curves[id] = curve }
                    else if source.kind == "LINE" { changed[id] = source }
                    else { throw unsupported }
                }
                continue
            }
            if let changes = edit.textChanges {
                for change in changes {
                    let before = texts[change.id]?.before ?? change.before
                    texts[change.id] = TextChange(id:change.id,before:before,value:change.value)
                }
                continue
            }
            if let attribute = edit.attribute {
                attributes[attribute.id] = attribute
                continue
            }
            if edit.properties != nil { continue }
            if edit.curve != nil {
                if gone.contains(edit.id) { continue }
                if !created.contains(edit.id) && parents[edit.id] == nil {
                    guard let curve = CurveEdit(in:scene,id:edit.id) else { throw unsupported }
                    curves[edit.id] = curve
                }
                continue
            }
            if let spline = edit.spline {
                if scene.baseSplines[spline.id] != nil || parents[spline.id] != nil { continue }
                created.insert(spline.id)
                continue
            }
            if edit.primitive != nil {
                guard created.insert(edit.id).inserted else { throw unsupported }
                continue
            }
            if edit.dimension != nil {
                guard scene.dimensions.isEmpty || (snapshotDimensions && ext == "dxf") else {
                    throw CADFailure(reason:"无法安全写入尺寸关联，已保留本地工作副本。")
                }
                continue
            }
            if edit.hatch != nil { continue }
            if let poly = edit.poly {
                for id in poly.remove {
                    if scene.basePolylines[id] != nil {
                        if removals[id] != nil { continue }
                        guard let shape = scene.polylines[id], poly.add.contains(where:{ $0.id == id }) else {
                            throw CADFailure(reason:"无法保留被移除的原始多段线引用，已阻止导出。")
                        }
                        shapes[id] = shape
                    } else if parents[id] != nil {
                        if !poly.add.contains(where:{ $0.id == id }) { parents.removeValue(forKey:id) }
                    } else if created.remove(id) == nil { throw unsupported }
                }
                for path in poly.add where scene.basePolylines[path.id] == nil && parents[path.id] == nil {
                    guard created.insert(path.id).inserted else { throw unsupported }
                }
                continue
            }
            if let change = edit.blockEdit {
                let targets = try scene.targets(change)
                if ext == "dwg" {
                    try definitions.add(change,targets:targets,scene:scene)
                    let delta = try change.matrix()
                    if let member = change.member {
                        if change.path != nil { continue }
                        // Apply once to the shared member, regardless of instance count.
                        memberOwners[member] = change.definition
                        dwgTransforms[member] = delta * (dwgTransforms[member] ?? matrix_identity_double3x3)
                        continue
                    }
                    var visited = Set<UInt64>()
                    for i in targets {
                        let node = scene.blocks[i]
                        if node.parent != nil && change.path != nil { continue }
                        // Multiple occurrences of a nested INSERT share one record.
                        // Ordinary copies are written from their final world basis below.
                        if node.parent == nil, parents[node.reference] != nil { continue }
                        guard visited.insert(node.reference).inserted else { continue }
                        inserts[node.reference] = node
                        dwgTransforms[node.reference] = delta * (dwgTransforms[node.reference] ?? matrix_identity_double3x3)
                    }
                    continue
                }
                try definitions.add(change,targets:targets,scene:scene)
                for i in targets where change.member == nil {
                    let node = scene.blocks[i]
                    guard node.parent == nil else { continue }
                    inserts[node.reference] = node
                }
                continue
            }
            if let pattern = edit.pattern {
                if !pattern.linked {
                    try definitions.inherit(pattern,primary:edit.id,scene:scene)
                    let sources = pattern.sources(edit.id)
                    for i in pattern.activeIndices { copy(pattern.ids[i],from:sources[i % sources.count]) }
                }
                continue
            }
            if let id = edit.duplicate, let tool = edit.tool, [.copy,.offset,.mirror].contains(tool) {
                copy(id,from:edit.id)
                continue
            }
            if let cut = edit.cut {
                let id = cut.first
                if let extra = cut.extra { copy(extra,from:id) }
                if !gone.contains(id) && !created.contains(id) && parents[id] == nil {
                    if let curve = CurveEdit(in:scene,id:id) { curves[id] = curve }
                    else if let line = scene.lines.first(where:{ $0.id == id && $0.kind == "LINE" }) { changed[id] = line }
                    else { throw unsupported }
                }
                continue
            }
            if let pair = edit.pair {
                let affected = pair.tool.corner ? [pair.first,pair.second] : [pair.first]
                for id in affected where !gone.contains(id) && !created.contains(id) && parents[id] == nil {
                    guard let line = scene.lines.first(where:{ $0.id == id && $0.kind == "LINE" }) else { throw unsupported }
                    changed[id] = line
                }
                if pair.tool.corner { created.insert(edit.id) }
                continue
            }
            if gone.contains(edit.id) || created.contains(edit.id) || parents[edit.id] != nil { continue }
            guard [.move,.rotate,.scale,.lengthen].contains(edit.tool ?? .move),
                  let line = scene.lines.first(where:{ $0.id == edit.id && $0.kind == "LINE" }) else {
                throw CADFailure(reason:"当前版本无法安全写入此类编辑，修改仍保存在本机。")
            }
            if parents[edit.id] == nil { changed[edit.id] = line }
        }
        var seen = Set<UInt64>()
        var additions = [Segment]()
        for edge in scene.lines {
            let id = scene.arrayID(edge)
            guard created.contains(id) || parents[id] != nil, seen.insert(id).inserted else { continue }
            let object = scene.arrayObject(edge)
            if let i = object.block { inserts[id] = scene.blocks[i] }
            additions.append(object)
        }
        let blockChanges = !inserts.isEmpty || !memberOwners.isEmpty || definitions.active
        if blockChanges {
            guard scene.omissions.isEmpty, scene.invisibleCount == 0 else { throw DXFInsert.invalid }
        }
        let newSplines = scene.splines.filter { created.contains($0.key) || parents[$0.key] != nil }
        let revised = scene.splines.filter { scene.baseSplines[$0.key] != nil && scene.baseSplines[$0.key] != $0.value }
        guard revised.isEmpty || (scene.omissions.isEmpty && scene.invisibleCount == 0) else { throw unsupported }
        let newPaths = scene.polylines.filter { created.contains($0.key) || parents[$0.key] != nil }
        let newArcs = scene.arcs.filter { created.contains($0.key) || parents[$0.key] != nil }
        let newCircles = scene.circles.filter { created.contains($0.key) || parents[$0.key] != nil }
        if (!revised.isEmpty || !removals.isEmpty || !changed.isEmpty || !shapes.isEmpty || !curves.isEmpty || blockChanges) && scene.base.contains(where:{ $0.kind == "DIMENSION" }) {
            throw CADFailure(reason:"无法复核原图尺寸与编辑后几何的关联，已阻止导出。")
        }
        guard additions.count == parents.count + created.count else { throw CADFailure(reason:"无法确认副本数量。") }
        if revised.isEmpty && removals.isEmpty && scene.dimensions.isEmpty && scene.hatchSpecs.isEmpty && texts.isEmpty && attributes.isEmpty && !blockChanges && changed.isEmpty && curves.isEmpty && shapes.isEmpty && additions.isEmpty && properties.isEmpty { return CADCopy(original,original:true) }
        var dimensions = DXFDimensions()
        let patched: Data
        var handles = [UInt64:UInt64]()
        let converted = curves.filter { scene.baseCircles[$0.key] != nil && $0.value.angles != nil }
        if !converted.isEmpty && (!scene.omissions.isEmpty || scene.invisibleCount != 0) { throw unsupported }
        if ext == "dwg" {
            let geometryCount = revised.count + converted.count + additions.count + shapes.count + dwgTransforms.count
            guard scene.omissions.isEmpty, geometryCount + attributes.count + texts.count <= 10000 else {
                throw CADFailure(reason:"DWG 修改导出要求预览无缺失，新增图元、修剪的整圆与更改的多段线、图块引用、文字、属性和块内直线合计不超过 10,000 个。")
            }
            var buffers = [UnsafeMutablePointer<OCVertexData>]()
            defer { for buffer in buffers { buffer.deallocate() } }
            var vertexTotal = 0
            func pathEntry(_ path: Polyline) throws -> OCAddition {
                let count = path.vertices.count
                vertexTotal += count
                guard (2...20000).contains(count), vertexTotal <= 2000000 else {
                    throw CADFailure(reason:"多段线顶点数超出 DWG 写入范围，已保留本地修改。")
                }
                let buffer = UnsafeMutablePointer<OCVertexData>.allocate(capacity:count)
                buffers.append(buffer)
                for (i,v) in path.vertices.enumerated() {
                    buffer.advanced(by:i).initialize(to:OCVertexData(x:v.point.x,y:v.point.y,bulge:v.bulge,
                                                                   start:v.start,end:v.end))
                }
                var entry = OCAddition()
                entry.kind = 3
                entry.a = OCPoint(x:0,y:0,z:path.z)
                entry.vertices = UnsafePointer(buffer)
                entry.vertex_count = UInt32(count)
                entry.closed = path.closed ? 1 : 0
                return entry
            }
            var names = [UnsafeMutablePointer<CChar>]()
            defer { for name in names { free(name) } }
            let fills = DWGHatchBatch()
            try fills.prepare(scene,curves:curves,shapes:shapes)
            defer { withExtendedLifetime(fills) {} }
            if !fills.entries.isEmpty {
                guard geometryCount == shapes.count + additions.count, parents.isEmpty,
                      changed.isEmpty, attributes.isEmpty, texts.isEmpty,
                      !blockChanges, removals.isEmpty else {
                    throw CADFailure(reason:"修改 DWG 填充时可同步新增独立几何，暂不能同时复制对象或修改无关原图图元。已保留本地修改。")
                }
            }
            var splineBuffers = [SplineBuffer]()
            defer { withExtendedLifetime(splineBuffers) {} }
            func splineEntry(_ curve: CADSpline) throws -> OCAddition {
                let buffer = try SplineBuffer(curve)
                splineBuffers.append(buffer)
                var entry = OCAddition()
                entry.kind = 11
                entry.spline = buffer.value
                entry.vertex_count = buffer.value.count
                return entry
            }
            var entries = fills.entries
            for curve in revised.values {
                var entry = try splineEntry(curve)
                entry.target = curve.id
                entries.append(entry)
            }
            for shape in shapes.values.sorted(by:{ $0.id < $1.id }) {
                var entry = try pathEntry(shape)
                entry.target = shape.id
                entries.append(entry)
            }
            for (id,matrix) in dwgTransforms {
                guard let owner = memberOwners[id] ?? inserts[id]?.definition else { throw unsupported }
                var entry = OCAddition()
                entry.kind = memberOwners[id] == nil ? 4 : 5
                entry.target = id
                entry.parent = owner
                entry.a = OCPoint(x:matrix.columns.2.x,y:matrix.columns.2.y,z:0)
                entry.b = OCPoint(x:matrix.columns.0.x,y:matrix.columns.0.y,z:0)
                entries.append(entry)
            }
            let multiline = Set(scene.labels.compactMap { $0.mtextWidth == nil ? nil : $0.textID })
            func writeText(_ id: UInt64,_ value: String,owner: UInt64?) throws {
                guard original.count > 20 else { throw unsupported }
                let page = Int(original[19]) + Int(original[20])*256
                let multi = owner == nil && multiline.contains(id)
                var encoded = multi ? try MText.dwg(value,page:page) : try CADText.legacy(value,page:page)
                encoded.append(0)
                guard let text = encoded.withUnsafeBytes({ raw in
                    strdup(raw.bindMemory(to:CChar.self).baseAddress!)
                }) else { throw unsupported }
                names.append(text)
                var entry = OCAddition()
                entry.kind = multi ? 9 : (owner == nil ? 8 : 6)
                entry.target = id
                entry.parent = owner ?? 0
                entry.value = UnsafePointer(text)
                entries.append(entry)
            }
            for attr in attributes.values { try writeText(attr.id,attr.value,owner:attr.owner) }
            for label in texts.values { try writeText(label.id,label.value,owner:nil) }
            var updates = curves
            for (id,arc) in converted {
                let geometry = arc.native
                var entry = OCAddition()
                entry.kind = 7
                entry.target = id
                entry.a = geometry.center
                entry.radius = geometry.radius
                entry.start = geometry.start
                entry.end = geometry.end
                entries.append(entry)
                updates[id] = nil
            }
            entries.sort { $0.target < $1.target }
            for line in additions {
                guard line.rgb == nil || scene.supportsProperties(line) else { throw unsupported }
                let name = try DWGProperties.layerName(line.layer,in:original)
                names.append(name)
                var entry = OCAddition()
                if let index = line.block {
                    guard let node = inserts[line.id], node.parent == nil, line.kind == "INSERT",
                          scene.blocks[index].reference == line.id, parents[line.id] != nil else { throw unsupported }
                    let matrix = node.memberBasis ?? node.basis
                    entry.kind = 4
                    entry.a = OCPoint(x:matrix.columns.2.x,y:matrix.columns.2.y,z:0)
                    entry.b = OCPoint(x:matrix.columns.0.x,y:matrix.columns.0.y,z:0)
                    entry.start = matrix.columns.1.x
                    entry.end = matrix.columns.1.y
                } else if let spline = newSplines[line.id] {
                    entry = try splineEntry(spline)
                } else if let path = newPaths[line.id] {
                    entry = try pathEntry(path)
                } else if let curve = CurveEdit(in:scene,id:line.id)?.native {
                    entry.kind = curve.arc == 0 ? 1 : 2
                    entry.a = curve.center
                    entry.radius = curve.radius
                    entry.start = curve.start
                    entry.end = curve.end
                } else {
                    guard line.kind == "LINE" else { throw unsupported }
                    entry.a = OCPoint(x:line.a.x,y:line.a.y,z:line.a.z)
                    entry.b = OCPoint(x:line.b.x,y:line.b.y,z:line.b.z)
                }
                entry.layer = UnsafePointer(name)
                entry.parent = parents[line.id] ?? 0
                entries.append(entry)
            }
            var first: UInt32 = 0
            let hasNewLayers = properties.contains { $0.create }
            let prepared = try DWGProperties.patch(original,scene:scene,changes:properties,handles:[:],
                                                   additions:[],creating:true)
            let source = hasNewLayers ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg") : project.url
            defer { if hasNewLayers { try? FileManager.default.removeItem(at:source) } }
            if hasNewLayers { try prepared.write(to:source,options:.atomic) }
            let shared = changed.isEmpty && curves.isEmpty && entries.isEmpty ? prepared :
                try DWGLinePatch.apply(prepared,source:source,changed:changed,curves:updates,
                                       additions:entries,first:&first)
            for (index,line) in additions.enumerated() {
                handles[line.id] = UInt64(first) + UInt64(index)
            }
            let isolated = try definitions.isolateDWG(shared,scene:scene,handles:handles)
            let erased = try DWGLinePatch.erasing(isolated,targets:removals)
            let filled = try fills.appending(to:erased,drawing:scene,handles:handles)
            patched = try DWGProperties.patch(filled,scene:scene,changes:properties,handles:handles,additions:additions)
        } else {
            let fills = scene.importedHatches.compactMap { $0.original }
            var ordinary = curves
            var linked = [UInt64:CADCircle]()
            for fill in fills {
                for id in fill.links where ordinary[id] != nil && scene.baseCircles[id] != nil {
                    guard let circle = scene.circles[id] else { throw DXFHatch.invalid }
                    linked[id] = circle
                    ordinary[id] = nil
                }
            }
            let updated = changed.isEmpty && ordinary.isEmpty ? original : try DXFPatch.update(original,lines:changed,curves:ordinary)
            var geometry = shapes
            for id in shapes.keys {
                if let source = scene.basePolylines[id] { geometry[id]?.layer = source.layer }
            }
            let paths = try DXFPolyline.patch(updated,shapes:geometry,circles:linked,fills:fills,splines:revised)
            let newLayers = Set(properties.filter { $0.create }.map { $0.layer })
            let appended = try DXFAppend.write(paths,additions:additions,parents:parents,
                                               paths:newPaths,circles:newCircles,arcs:newArcs,splines:newSplines,created:created,newLayers:newLayers,inserts:inserts)
            handles = appended.handles
            if !properties.isEmpty {
                for line in additions where line.rgb != nil {
                    properties.append(PropertyChange(object:line.id,layer:line.layer,rgb:line.rgb))
                }
            }
            let styled = try DXFProperties.patch(appended.data,scene:scene,changes:properties,handles:handles)
            let tagged = try AttributeChange.patch(styled,changes:attributes,labels:texts)
            let isolated = try definitions.patch(tagged,scene:scene,handles:handles)
            let filled = try DXFHatch.patch(isolated,scene:scene,handles:handles)
            let annotated = try dimensions.patch(filled,scene:scene)
            patched = try DXFErase.patch(annotated,targets:removals)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
        try patched.write(to:url,options:.atomic)
        defer { try? FileManager.default.removeItem(at:url) }
        let check = try Drawing.load(url)
        // Replaced paths can move within the local display list. Verify their
        // original vertices and arc parameters directly, not tessellation order.
        var expectedPaths = scene.polylines.mapValues { $0.exportGeometry }
        var expectedCircles = scene.circles
        var expectedArcs = scene.arcs
        let analytic = Set(newPaths.keys).union(newCircles.keys).union(newArcs.keys)
        var mapped = Set<UInt64>()
        for id in analytic {
            guard let handle = handles[id], mapped.insert(handle).inserted else { throw unsupported }
            if var path = expectedPaths.removeValue(forKey:id) {
                path.id = handle
                expectedPaths[handle] = path
            } else if let arc = expectedArcs.removeValue(forKey:id) {
                expectedArcs[handle] = arc
            } else if let circle = expectedCircles.removeValue(forKey:id) {
                expectedCircles[handle] = circle
            } else { throw unsupported }
        }
        try dimensions.verify(scene,check)
        let originalLabels = scene.labels.dropLast(dimensions.labels)
        let checkedLabels = check.labels.dropLast(dimensions.labels)
        let before = scene.lines.dropLast(dimensions.edges.count).filter { shapes[$0.id] == nil && curves[$0.id] == nil && !analytic.contains($0.id) }
        let after = check.lines.dropLast(dimensions.edges.count).filter { shapes[$0.id] == nil && curves[$0.id] == nil && !mapped.contains($0.id) }
        func mismatch(_ field: String) -> CADFailure {
            CADFailure(reason:"导出复核不一致（\(field)），未生成副本。")
        }
        var expectedSplines = scene.splines
        for (id,var curve) in newSplines {
            guard let mappedID = handles[id] else { throw unsupported }
            expectedSplines[id] = nil
            curve.id = mappedID
            expectedSplines[mappedID] = curve
        }
        guard check.splines == expectedSplines else { throw mismatch("样条控制点、节点或权重") }
        guard check.warning == 0, check.omissions == scene.omissions,
              check.invisibleCount == scene.invisibleCount else { throw mismatch("解析报告") }
        guard check.layouts == scene.layouts else { throw mismatch("布局列表") }
        try DXFInsert.verifySplines(scene,check,changes:definitions)
        if blockChanges {
            try DXFInsert.verify(scene,check,handles:handles,changes:definitions)
            guard checkedLabels.count == originalLabels.count,
                  zip(checkedLabels,originalLabels).allSatisfy({ DXFInsert.sameLabel($0.0,$0.1) }) else { throw mismatch("文字") }
            guard check.faces.count == scene.faces.count,
                  zip(check.faces,scene.faces).allSatisfy({ DXFInsert.sameFace($0.0,$0.1) }) else { throw mismatch("面片") }
        } else {
            guard checkedLabels == originalLabels else { throw mismatch("文字") }
            guard check.faces == scene.faces else { throw mismatch("面片") }
        }
        try DXFHatch.verify(scene,check,handles:handles)
        guard check.layers == scene.layers else { throw mismatch("图层列表") }
        guard check.layerInfo == scene.layerInfo else { throw mismatch("图层颜色或状态") }
        guard check.polylines == expectedPaths else { throw mismatch("多段线") }
        guard check.circles == expectedCircles else { throw mismatch("圆心或半径") }
        guard check.arcs.count == expectedArcs.count else { throw mismatch("圆弧数量") }
        for (handle,arc) in expectedArcs {
            guard let other = check.arcs[handle], arc.matches(other) else { throw mismatch("圆弧参数") }
        }
        var styles = [UInt64:Segment]()
        for line in additions where analytic.contains(line.id) {
            guard let handle = handles[line.id] else { throw unsupported }
            styles[handle] = line
        }
        for line in scene.lines where line.kind != "LOCAL_DIMENSION" && curves[line.id] != nil { styles[line.id] = line }
        mapped.formUnion(curves.keys)
        var verified = Set<UInt64>()
        for line in check.lines where mapped.contains(line.id) {
            guard let source = styles[line.id], line.block == nil,
                  source.layer == line.layer, source.rgb == line.rgb else { throw mismatch("新图元属性") }
            verified.insert(line.id)
        }
        guard verified == mapped else { throw mismatch("新图元数量") }
        guard after.count == before.count else { throw mismatch("线段数量") }
        for (a,b) in zip(after,before) {
            let key = String(b.id,radix:16,uppercase:true)
            let member = b.block.flatMap { definitions.members[$0]?[b.id] }
            guard a.id == (member ?? handles[b.id] ?? b.id), a.kind == b.kind, a.block == b.block else { throw mismatch("对象 " + key) }
            guard a.layer == b.layer, a.rgb == b.rgb else { throw mismatch("对象属性 " + key) }
            if blockChanges, a.block != nil {
                guard DXFInsert.close(a.a,b.a), DXFInsert.close(a.b,b.b) else { throw mismatch("图块坐标 " + key) }
                continue
            }
            guard a.a == b.a, a.b == b.b else { throw mismatch("坐标 " + key) }
        }
        return CADCopy(patched,original:patched == original)
    }
}
