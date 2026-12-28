import Foundation

enum DXFHatch {
    static let invalid = CADFailure(reason:"无法完整保留填充边界、颜色或关联，修改已保存在本机。")

    static func verify(_ scene: Drawing,_ check: Drawing,handles: [UInt64:UInt64]) throws {
        func near(_ a: Double,_ b: Double) -> Bool { abs(a-b) <= 1e-10 * max(1,abs(a),abs(b)) }
        guard scene.hatches.count == check.hatches.count else { throw invalid }
        let original = Set(scene.importedHatches.compactMap { $0.original?.id })
        let added = scene.hatchSpecs.keys.filter { !original.contains($0) }.sorted()
        let paths = scene.fillPaths(Set(added).union(scene.hatchSpecs.values.flatMap { $0.holes }))
        for (i,a) in scene.hatches.enumerated() {
            let b = check.hatches[i]
            guard a.islandMode == b.islandMode, a.roles == b.roles,
                  a.block == b.block, a.layer == b.layer, near(a.area,b.area),
                  a.firstRGB == b.firstRGB, a.lastRGB == b.lastRGB,
                  a.gradientPreset == b.gradientPreset, a.gradientTint == b.gradientTint, near(a.gradientShift,b.gradientShift),
                  a.gradientV.count == b.gradientV.count,
                  zip(a.gradientV,b.gradientV).allSatisfy({ near($0.0,$0.1) }),
                  a.rows.count == b.rows.count, a.triangles.count == b.triangles.count,
                  a.strokes.count == b.strokes.count else { throw invalid }
            if a.block != nil {
                guard a.rows == b.rows, a.followsLayer == b.followsLayer,
                      zip(a.strokes,b.strokes).allSatisfy({ DXFInsert.close($0,$1) }) else { throw invalid }
            }
            for (x,y) in zip(a.rows,b.rows) {
                guard near(x.angle,y.angle), x.origin == y.origin, x.offset == y.offset,
                      x.dashes == y.dashes else { throw invalid }
            }
            for (x,y) in zip(a.triangles,b.triangles) {
                guard (0..<4).allSatisfy({ near(x[$0],y[$0]) }) else { throw invalid }
            }
            if a.block != nil { continue }
            guard let record = b.original else { throw invalid }
            if i < scene.importedHatches.count {
                guard let old = a.original, old.id == record.id,
                      old.links == record.links, old.loops == record.loops else { throw invalid }
                if old.verifiedReactors && !record.verifiedReactors { throw invalid }
                let selected = scene.hatchSpecs[old.id] ?? old.spec
                if selected.style != .gradient, let index = selected.colorIndex {
                    guard record.spec.colorIndex == index, a.followsLayer == b.followsLayer else { throw invalid }
                }
            } else {
                let j = i-scene.importedHatches.count
                guard added.indices.contains(j), let spec = scene.hatchSpecs[added[j]] else { throw invalid }
                if spec.style != .gradient, let index = spec.colorIndex {
                    guard record.verifiedReactors, record.spec.colorIndex == index,
                          a.followsLayer == b.followsLayer else { throw invalid }
                }
                let keys = [added[j]]+spec.holes
                guard record.links == keys.map({ handles[$0] ?? $0 }), record.loops.count == keys.count else { throw invalid }
                for (key,id) in zip(keys,[record.id]+record.spec.holes) {
                    guard let source = paths[key], let loop = record.loops[id], source.z == loop.z,
                          source.vertices.count == loop.vertices.count,
                          zip(source.vertices,loop.vertices).allSatisfy({ $0.point == $1.point && $0.bulge == $1.bulge }) else { throw invalid }
                }
            }
        }
    }

    private struct Field {
        let code: Int
        let value: String
        let start: Int
        let range: Range<Int>
    }

    // Process the final DXF so that new paths already have persistent handles.
    // Retain the original bytes outside the exact fields being changed.
    static func patch(_ data: Data, scene: Drawing, handles: [UInt64:UInt64]) throws -> Data {
        var roleUpdates = [UInt64:[UInt8]]()
        for (before,after) in zip(scene.importedHatches,scene.hatches) where before.roles != after.roles {
            guard let id = before.original?.id, id == after.original?.id else { throw invalid }
            if scene.hatchSpecs[id] == nil { roleUpdates[id] = after.roles }
        }
        guard !scene.hatchSpecs.isEmpty || !roleUpdates.isEmpty else { return data }
        guard !data.contains(0), scene.hatchSpecs.count <= 10000 else { throw invalid }
        var index = data.startIndex
        func read() throws -> Range<Int> {
            guard index < data.endIndex else { throw invalid }
            let start = index
            let end = data[index...].firstIndex(of:10) ?? data.endIndex
            index = min(end+1,data.endIndex)
            return start..<(end > start && data[end-1] == 13 ? end-1 : end)
        }
        func text(_ range: Range<Int>) -> String {
            String(decoding:data[range],as:UTF8.self).trimmingCharacters(in:.whitespaces)
        }
        var section = "", kind = "", variable = "", version = ""
        var owner: UInt64?, block: UInt64?, seed: Field?, end: Int?
        var used = Set<UInt64>(), maximum: UInt64 = 0
        var records = [UInt64:[Field]]()
        var fields = [Field]()
        let imported = Set(scene.importedHatches.compactMap { $0.original?.id })
        let fresh = scene.hatchSpecs.keys.filter { !imported.contains($0) }.sorted()
        func persistent(_ id: UInt64) -> UInt64 { handles[id] ?? id }
        let paths = scene.fillPaths(Set(fresh).union(scene.hatchSpecs.values.flatMap { $0.holes }))
        var boundaries = Set<UInt64>()
        for key in fresh {
            guard let spec = scene.hatchSpecs[key] else { throw invalid }
            boundaries.formUnion(([key]+spec.holes).map(persistent))
        }
        while index < data.endIndex {
            let start = index
            guard let code = Int(text(try read())) else { throw invalid }
            let range = try read()
            let value = text(range)
            let field = Field(code:code,value:value,start:start,range:range)
            if code == 0 {
                if let first = fields.first, first.code == 5, let id = UInt64(first.value,radix:16),
                   (kind == "HATCH" && (scene.hatchSpecs[id] != nil || roleUpdates[id] != nil)) ||
                   ((kind == "LWPOLYLINE" || kind == "CIRCLE") && boundaries.contains(id)) {
                    records[id] = fields
                }
                fields.removeAll(keepingCapacity:true)
                block = nil
                kind = value
                if kind == "ENDSEC" {
                    if section == "ENTITIES" {
                        guard end == nil else { throw invalid }
                        end = start
                    }
                    section = ""
                }
                continue
            }
            if kind == "SECTION", code == 2, section.isEmpty { section = value }
            if section == "HEADER" {
                if code == 9 { variable = value }
                if variable == "$ACADVER", code == 1 { version = value }
                if variable == "$HANDSEED", code == 5 {
                    guard seed == nil else { throw invalid }
                    seed = field
                }
            } else if code == 5 || code == 105 {
                guard let id = UInt64(value,radix:16), used.insert(id).inserted else { throw invalid }
                maximum = max(maximum,id)
                if kind == "BLOCK_RECORD" { block = id }
            }
            if (320...369).contains(code) || (390...399).contains(code) || [480,481,1005].contains(code) {
                guard let ref = UInt64(value,radix:16) else { throw invalid }
                maximum = max(maximum,ref)
            }
            if section == "TABLES", kind == "BLOCK_RECORD", code == 2, value.uppercased() == "*MODEL_SPACE" {
                guard owner == nil, let block else { throw invalid }
                owner = block
            }
            if section == "ENTITIES", kind == "HATCH" || kind == "LWPOLYLINE" || kind == "CIRCLE" {
                guard fields.count < 600010 else { throw invalid }
                fields.append(field)
            }
        }
        guard kind == "EOF", ["AC1018","AC1021","AC1024","AC1027","AC1032"].contains(version),
              let owner, let end, let seed, seed.range.upperBound < end,
              var next = UInt64(seed.value,radix:16), next > maximum,
              next < UInt64(UInt32.max)-UInt64(fresh.count) else { throw invalid }
        let eol = data[seed.range.upperBound] == 13 ? "\r\n" : "\n"
        func hex(_ id: UInt64) -> String { String(id,radix:16,uppercase:true) }
        func pair(_ code: Int,_ value: Any) -> String { String(format:"%3d",code)+eol+String(describing:value)+eol }
        var changes = [(Range<Int>,String)]()
        var reactors = [UInt64:[UInt64]]()
        func updateRoles(_ fields: [Field],_ roles: [UInt8]) throws {
            let flags = fields.filter { $0.code == 92 }
            guard flags.count == roles.count else { throw invalid }
            for (field,role) in zip(flags,roles) {
                guard let old = Int(field.value), old >= 0 else { throw invalid }
                changes.append((field.range,String((old & ~17) | Int(role))))
            }
        }
        for (id,roles) in roleUpdates {
            guard let fields = records[id], fields.contains(where:{ $0.code == 75 && Int($0.value) == 1 }) else { throw invalid }
            try updateRoles(fields,roles)
        }
        var additions = ""
        for key in scene.hatchSpecs.keys.sorted() {
            guard let spec = scene.hatchSpecs[key] else { throw invalid }
            let existing = imported.contains(key)
            let source = scene.hatches.first { $0.original?.id == key }?.original
            guard let path = source?.outer ?? paths[key] else { throw invalid }
            let hatch = try spec.build(path,in:source?.loops ?? paths)
            guard hatch.firstRGB <= 0xffffff, hatch.lastRGB <= 0xffffff else { throw invalid }
            let solid = hatch.rows.isEmpty
            let name = solid ? "SOLID" : "OPENCAD"
            let color: String
            if spec.style != .gradient, let index = spec.colorIndex {
                guard (1...256).contains(index), index == 256 || oc_aci_rgb(UInt32(index)) == hatch.firstRGB else { throw invalid }
                color = index == 256 ? "" : pair(62,index)
            } else {
                color = pair(420,hatch.firstRGB)
            }
            var style = pair(76,solid ? 1 : 2)
            if !solid {
                style += pair(52,0.0)+pair(41,1.0)+pair(77,0)+pair(78,hatch.rows.count)
                for row in hatch.rows {
                    style += pair(53,row.angle * 180 / Double.pi)+pair(43,row.origin.x)+pair(44,row.origin.y)
                    style += pair(45,row.offset.x)+pair(46,row.offset.y)+pair(79,row.dashes.count)
                    for dash in row.dashes { style += pair(49,dash) }
                }
            }
            var gradient = ""
            if spec.style == .gradient {
                gradient = pair(450,1)+pair(451,0)+pair(460,spec.angle * Double.pi / 180)
                gradient += pair(461,hatch.gradientShift)+pair(452,hatch.gradientTint == nil ? 0 : 1)
                gradient += pair(462,hatch.gradientTint ?? 0.0)+pair(453,2)
                gradient += pair(463,0.0)+pair(421,hatch.firstRGB)+pair(463,1.0)+pair(421,hatch.lastRGB)
                gradient += pair(470,(spec.gradientPreset ?? .linear).rawValue)
            }
            if existing {
                guard let f = records[key], f.map({ $0.code }).starts(with:[5,330,100,8]),
                      UInt64(f[1].value,radix:16) == owner, f[2].value == "AcDbEntity",
                      let sub = f.firstIndex(where:{ $0.code == 100 && $0.value == "AcDbHatch" }), sub >= 4,
                      f[4..<sub].allSatisfy({ [62,420].contains($0.code) }),
                      let n = f.firstIndex(where:{ $0.code == 2 }), n > sub, n+2 < f.count,
                      f[n+1].code == 70, f[n+2].code == 71,
                      let s = f.firstIndex(where:{ $0.code == 76 }),
                      let t = f.firstIndex(where:{ $0.code == 98 }), s > n+2, t > s,
                      f[s..<t].allSatisfy({ [76,52,41,77,78,53,43,44,45,46,79,49].contains($0.code) }),
                      let count = Int(f[t].value), (0...100000).contains(count),
                      t+1+2*count <= f.count else { throw invalid }
                let g = t+1+2*count
                guard f[(t+1)..<g].allSatisfy({ [10,20].contains($0.code) }),
                      f[g...].allSatisfy({ [450,451,460,461,452,462,453,463,63,421,470].contains($0.code) }),
                      let last = f.last else { throw invalid }
                changes.append((f[4].start..<f[sub].start,color))
                changes.append((f[n].range,name))
                changes.append((f[n+1].range,solid ? "1" : "0"))
                guard f[s-1].code == 75 else { throw invalid }
                changes.append((f[s-1].range,String(spec.mode.rawValue)))
                if spec.mode != .normal {
                    guard let current = scene.hatches.first(where:{ $0.original?.id == key }) else { throw invalid }
                    try updateRoles(f,current.roles)
                }
                changes.append((f[s].start..<f[t].start,style))
                changes.append((f[g-1].range.upperBound..<last.range.upperBound,gradient.isEmpty ? "" : eol+String(gradient.dropLast())))
            } else {
                guard PropertyChange.validName(path.layer), version >= "AC1021" || path.layer.utf8.allSatisfy({ $0 < 128 }) else { throw invalid }
                additions += pair(0,"HATCH")+pair(5,hex(next))+pair(330,hex(owner))+pair(100,"AcDbEntity")
                additions += pair(8,path.layer)+color+pair(100,"AcDbHatch")+pair(10,0.0)+pair(20,0.0)+pair(30,path.z)
                additions += pair(210,0.0)+pair(220,0.0)+pair(230,1.0)+pair(2,name)+pair(70,solid ? 1 : 0)
                additions += pair(71,1)+pair(91,1+spec.holes.count)
                for (i,id) in ([key]+spec.holes).enumerated() {
                    let role = Int(hatch.roles[i])
                    guard let loop = paths[id] else { throw invalid }
                    let handle = persistent(id)
                    reactors[handle,default:[]].append(next)
                    if let circle = scene.circles[id] {
                        additions += pair(92,role)+pair(93,1)+pair(72,2)
                        additions += pair(10,circle.center.x)+pair(20,circle.center.y)+pair(40,circle.radius)
                        additions += pair(50,0)+pair(51,360)+pair(73,1)+pair(97,1)+pair(330,hex(handle))
                        continue
                    }
                    let curved = loop.vertices.contains { $0.bulge != 0 }
                    additions += pair(92,role | 2)+pair(72,curved ? 1 : 0)+pair(73,1)+pair(93,loop.vertices.count)
                    for v in loop.vertices {
                        additions += pair(10,v.point.x)+pair(20,v.point.y)
                        if curved { additions += pair(42,v.bulge) }
                    }
                    additions += pair(97,1)+pair(330,hex(handle))
                }
                additions += pair(75,spec.mode.rawValue)+style+pair(98,0)+gradient
                next += 1
            }
        }
        if !fresh.isEmpty {
            changes.append((seed.range,hex(next)))
            changes.append((end..<end,additions))
        }
        for (id,refs) in reactors {
            guard let f = records[id], f.map({ $0.code }).starts(with:[5,330,100,8]),
                  UInt64(f[1].value,radix:16) == owner, f[2].value == "AcDbEntity",
                  f.contains(where:{ $0.code == 100 && ["AcDbPolyline","AcDbCircle"].contains($0.value) }),
                  !f.contains(where:{ $0.code == 102 || $0.code == 67 || $0.code >= 1000 }) else { throw invalid }
            let links = refs.map { pair(330,hex($0)) }.joined()
            changes.append((f[1].start..<f[1].start,pair(102,"{ACAD_REACTORS")+links+pair(102,"}")))
        }
        var result = Data(), cursor = data.startIndex
        for (range,value) in changes.sorted(by:{ $0.0.lowerBound < $1.0.lowerBound }) {
            guard range.lowerBound >= cursor else { throw invalid }
            result.append(data[cursor..<range.lowerBound])
            result.append(contentsOf:value.utf8)
            cursor = range.upperBound
        }
        result.append(data[cursor...])
        return result
    }
}
