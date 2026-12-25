import Foundation

// Own the C arrays for the whole duration of the native repack.
final class DWGHatchBatch {
    private var buffers = [UnsafeMutablePointer<OCHatchRow>]()
    private var dashes = [UnsafeMutablePointer<Double>]()
    private(set) var entries = [OCAddition]()
    private var budget = 16_000_000

    deinit {
        for p in buffers { p.deallocate() }
        for p in dashes { p.deallocate() }
    }

    func prepare(_ drawing: Drawing,curves: [UInt64:CurveEdit]) throws {
        let invalid = CADFailure(reason:"R2000 DWG 填充写回限原图填充样式与关联整圆。请使用原色、ACI 索引色或随图层，避免渐变或同时修改无关对象。")
        guard !drawing.hatchSpecs.isEmpty || !curves.isEmpty else { return }
        var pending = Set(drawing.hatchSpecs.keys)
        var linked = Set<UInt64>()
        for (i,base) in drawing.importedHatches.enumerated() {
            guard let source = base.original else { throw invalid }
            let changed = source.links.filter { $0 != 0 && curves[$0] != nil }
            let style = pending.remove(source.id) != nil
            guard style || !changed.isEmpty else { continue }
            guard entries.count < 10000, drawing.hatches.indices.contains(i),
                  drawing.hatches[i].original?.id == source.id else { throw invalid }
            for id in changed {
                guard drawing.circles[id] != nil, linked.insert(id).inserted else { throw invalid }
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
                if spec.samePattern(as:source.spec) {
                    if entry.hatch_color != 0 || !changed.isEmpty { entries.append(entry) }
                    continue
                }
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
            entries.append(entry)
        }
        guard pending.isEmpty, entries.isEmpty || linked == Set(curves.keys) else { throw invalid }
    }
}
