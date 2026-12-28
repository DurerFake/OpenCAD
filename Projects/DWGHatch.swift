import Foundation

// Own the C arrays for the whole duration of the native repack.
final class DWGHatchBatch {
    private var buffers = [UnsafeMutablePointer<OCHatchRow>]()
    private var dashes = [UnsafeMutablePointer<Double>]()
    private(set) var entries = [OCAddition]()
    private var names = [UnsafeMutablePointer<CChar>]()
    private var loops = [UnsafeMutablePointer<UInt64>]()
    private var roleBuffers = [UnsafeMutablePointer<UInt8>]()
    private var fresh = [UInt64]()
    private var budget = 16_000_000

    deinit {
        for p in names { free(p) }
        for p in roleBuffers { p.deallocate() }
        for p in loops { p.deallocate() }
        for p in buffers { p.deallocate() }
        for p in dashes { p.deallocate() }
    }

    func prepare(_ drawing: Drawing,curves: [UInt64:CurveEdit],shapes: [UInt64:Polyline]) throws {
        let invalid = CADFailure(reason:"无法确认原有 DWG 填充的样式与关联边界。请使用原色、ACI 索引色或随图层，避免渐变或同时修改无关对象。")
        let edited = Set(curves.keys).union(shapes.keys)
        guard !drawing.hatchSpecs.isEmpty || !edited.isEmpty else { return }
        var pending = Set(drawing.hatchSpecs.keys)
        var linked = Set<UInt64>()
        for (i,base) in drawing.importedHatches.enumerated() {
            guard let source = base.original else { throw invalid }
            let changed = source.links.filter { $0 != 0 && edited.contains($0) }
            let style = pending.remove(source.id) != nil
            guard style || !changed.isEmpty else { continue }
            guard entries.count < 10000, drawing.hatches.indices.contains(i),
                  drawing.hatches[i].original?.id == source.id else { throw invalid }
            for id in changed {
                guard drawing.circles[id] != nil || shapes[id]?.closed == true, linked.insert(id).inserted else { throw invalid }
            }
            var entry = OCAddition()
            entry.kind = 10
            entry.target = source.id
            if style {
                let hatch = drawing.hatches[i]
                guard let spec = drawing.hatchSpecs[source.id], spec.style != .gradient,
                      hatch.firstRGB == hatch.lastRGB, hatch.rows.count <= 128 else { throw invalid }
                if let index = spec.colorIndex {
                    guard (1...256).contains(index), hatch.followsLayer == (index == 256) else { throw invalid }
                    let expected = index == 256 ? drawing.layerInfo[hatch.layer]?.rgb : oc_aci_rgb(UInt32(index))
                    guard expected == hatch.firstRGB else { throw invalid }
                    if index != source.spec.colorIndex { entry.hatch_color = UInt32(index) }
                } else {
                    guard hatch.firstRGB == base.firstRGB, hatch.followsLayer == base.followsLayer else { throw invalid }
                }
                if spec.samePattern(as:source.spec) && spec.mode == source.spec.mode && hatch.roles == base.roles {
                    if entry.hatch_color != 0 || !changed.isEmpty { entries.append(entry) }
                    continue
                }
                if spec.mode != .normal && (spec.mode != source.spec.mode || hatch.roles != base.roles) { setRoles(hatch,entry:&entry) }
                try pattern(hatch,entry:&entry)
            } else if drawing.hatches[i].roles != base.roles {
                guard base.islandMode == .outer else { throw invalid }
                setRoles(drawing.hatches[i],entry:&entry)
            }
            entries.append(entry)
        }
        guard entries.isEmpty || linked == edited else { throw invalid }
        fresh = pending.sorted()
    }

    private func setRoles(_ hatch: Hatch,entry: inout OCAddition) {
        let storage = UnsafeMutablePointer<UInt8>.allocate(capacity:hatch.roles.count)
        roleBuffers.append(storage)
        for (i,role) in hatch.roles.enumerated() { storage.advanced(by:i).initialize(to:role) }
        entry.loop_count = UInt32(hatch.roles.count)
        entry.roles = UnsafePointer(storage)
    }

    private func pattern(_ hatch: Hatch,entry: inout OCAddition) throws {
        let invalid = DXFHatch.invalid
        guard hatch.rows.count <= 128 else { throw invalid }
        entry.hatch_mode = UInt32(hatch.islandMode.rawValue+1)
        entry.restyle = 1
        entry.rows = UInt32(hatch.rows.count)
        if !hatch.rows.isEmpty {
            let buffer = UnsafeMutablePointer<OCHatchRow>.allocate(capacity:hatch.rows.count)
            buffers.append(buffer)
            for (j,row) in hatch.rows.enumerated() {
                budget -= 48 + 9*row.dashes.count
                guard budget >= 0, row.dashes.count <= 64 else { throw invalid }
                var native = OCHatchRow(angle:row.angle,x:row.origin.x,y:row.origin.y,
                    dx:row.offset.x,dy:row.offset.y,count:UInt32(row.dashes.count),dashes:nil)
                if !row.dashes.isEmpty {
                    let p = UnsafeMutablePointer<Double>.allocate(capacity:row.dashes.count)
                    dashes.append(p)
                    for (k,dash) in row.dashes.enumerated() { p.advanced(by:k).initialize(to:dash) }
                    native.dashes = UnsafePointer(p)
                }
                buffer.advanced(by:j).initialize(to:native)
            }
            entry.pattern = UnsafePointer(buffer)
        }
    }

    // Geometry and block edits may allocate persistent handles. Only after
    // those are final can we attach a HATCH and its reverse boundary links.
    func appending(to data: Data,drawing: Drawing,handles: [UInt64:UInt64]) throws -> Data {
        guard !fresh.isEmpty else { return data }
        let invalid = CADFailure(reason:"新增 DWG 填充需要未被其他填充占用的圆或闭合轻量多段线，颜色请选择 ACI 索引色或随图层。渐变仅保留在工作副本。")
        guard drawing.invisibleCount == 0, fresh.count <= 10000 else { throw invalid }
        var additions = [OCAddition]()
        var used = Set<UInt64>()
        let boundaries = drawing.fillPaths(Set(fresh))
        for (position,key) in fresh.enumerated() {
            let i = drawing.importedHatches.count + position
            guard drawing.hatches.indices.contains(i), let boundary = boundaries[key],
                  let spec = drawing.hatchSpecs[key], spec.style != .gradient,
                  let index = spec.colorIndex, (1...256).contains(index), spec.holes.count < 512 else { throw invalid }
            let hatch = drawing.hatches[i]
            let expected = index == 256 ? drawing.layerInfo[hatch.layer]?.rgb : oc_aci_rgb(UInt32(index))
            guard hatch.block == nil, hatch.original == nil, hatch.layer == boundary.layer,
                  expected == hatch.firstRGB, hatch.firstRGB == hatch.lastRGB,
                  hatch.followsLayer == (index == 256) else { throw invalid }
            let name = try DWGProperties.layerName(hatch.layer,in:data)
            names.append(name)
            let ids = ([key]+spec.holes).map { handles[$0] ?? $0 }
            guard ids.allSatisfy({ $0 > 0 && $0 <= UInt64(UInt32.max) && used.insert($0).inserted }),
                  used.count <= 100000 else { throw invalid }
            let buffer = UnsafeMutablePointer<UInt64>.allocate(capacity:ids.count)
            loops.append(buffer)
            for (j,id) in ids.enumerated() { buffer.advanced(by:j).initialize(to:id) }
            var entry = OCAddition()
            entry.kind = 12
            entry.layer = UnsafePointer(name)
            entry.hatch_color = UInt32(index)
            entry.a.z = boundary.z
            entry.loops = UnsafePointer(buffer)
            if spec.mode != .normal { setRoles(hatch,entry:&entry) }
            entry.loop_count = UInt32(ids.count)
            try pattern(hatch,entry:&entry)
            additions.append(entry)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        try data.write(to:url,options:.atomic)
        defer { try? FileManager.default.removeItem(at:url) }
        var first: UInt32 = 0
        return try DWGLinePatch.apply(data,source:url,changed:[:],additions:additions,first:&first)
    }
}
