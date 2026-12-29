import Foundation
import simd

/// A private edit requires new definitions along the path from the model
/// reference to the edited record. Sibling references retain their definitions.
struct DXFDefinitions {
    typealias Matrix = simd_double3x3
    static let invalid = CADFailure(reason:"无法安全复制图块定义或核对成员引用，已保留本机修改。")
    var shared = [UInt64:Matrix]()
    var local = [Int:[UInt64:Matrix]]()
    var definitions = [Int:UInt64]()
    var members = [Int:[UInt64:UInt64]]()
    var active: Bool { !shared.isEmpty || !local.isEmpty }

    mutating func add(_ change: BlockEdit,targets: [Int],scene: Drawing) throws {
        let delta = try change.matrix()
        var done = Set<UInt64>()
        for i in targets {
            let node = scene.blocks[i]
            guard let owner = change.member == nil ? node.parent : i else { continue }
            let id = change.member ?? node.reference
            if change.path == nil {
                if done.insert(id).inserted { shared[id] = delta * (shared[id] ?? matrix_identity_double3x3) }
                if let old = local[owner]?[id] { local[owner]?[id] = delta * old }
            } else {
                let old = local[owner]?[id] ?? shared[id] ?? matrix_identity_double3x3
                local[owner,default:[:]][id] = delta * old
            }
        }
    }

    mutating func inherit(_ pattern: LinePattern,primary: UInt64,scene: Drawing) throws {
        guard !local.isEmpty else { return }
        var byRoot = [UInt64:[([UInt64],[UInt64:Matrix])]]()
        for (i,changes) in local {
            let path = scene.referencePath(i)
            byRoot[path[0],default:[]].append((Array(path.dropFirst()),changes))
        }
        let sources = pattern.sources(primary)
        var paths = [[UInt64]:Int]()
        for i in scene.blocks.indices { paths[scene.referencePath(i)] = i }
        for j in pattern.activeIndices {
            let id = pattern.ids[j]
            for (suffix,changes) in byRoot[sources[j % sources.count]] ?? [] {
                guard let i = paths[[id]+suffix] else { throw Self.invalid }
                local[i] = changes
            }
        }
    }

    private struct Record {
        var kind: String
        var start: Int
        var end: Int
        var codes = [Int]()
        var values = [String]()
        var id: UInt64? { hex(5) }
        func hex(_ code: Int) -> UInt64? {
            guard let i = codes.firstIndex(of:code) else { return nil }
            return UInt64(values[i],radix:16)
        }
        func number(_ code: Int,default fallback: Double? = nil) throws -> Double {
            if let i = codes.firstIndex(of:code), let n = Double(values[i]), n.isFinite { return n }
            if !codes.contains(code), let fallback { return fallback }
            throw DXFDefinitions.invalid
        }
        mutating func set(_ code: Int,_ value: String) throws {
            guard let i = codes.firstIndex(of:code) else { throw DXFDefinitions.invalid }
            values[i] = value
        }
        func bytes(_ eol: String) -> Data {
            var text = "  0"+eol+kind+eol
            for (code,value) in zip(codes,values) { text += String(code)+eol+value+eol }
            return Data(text.utf8)
        }
        mutating func transform(_ delta: Matrix,base: SIMD2<Double>) throws {
            if kind == "LINE" {
                guard codes == [5,330,100,8,100,10,20,30,11,21,31], values[4] == "AcDbLine" else {
                    throw DXFDefinitions.invalid
                }
                for code in [10,11] {
                    let p = try SIMD3(number(code)-base.x,number(code+10)-base.y,1)
                    let q = delta*p
                    guard q.x.isFinite, q.y.isFinite else { throw DXFDefinitions.invalid }
                    try set(code,String(q.x+base.x))
                    try set(code+10,String(q.y+base.y))
                }
            } else if kind == "INSERT" {
                let source = try DXFInsert(codes:codes,values:values,range:start..<end)
                let theta = try number(50,default:0) * Double.pi / 180
                let x = try number(41,default:1), y = try number(42,default:1)
                let c = cos(theta), s = sin(theta)
                let origin = try SIMD3(number(10),number(20),1)
                let m = Matrix(columns:(.init(c*x,s*x,0),.init(-s*y,c*y,0),origin))
                let node = BlockInstance(parent:nil,reference:0,definition:0,basis:m*delta,layer:source.layer)
                let fields = try source.geometry(node)
                codes.removeSubrange(6...)
                values.removeSubrange(6...)
                for i in stride(from:0,to:fields.count,by:2) {
                    guard let code = Int(fields[i].trimmingCharacters(in:.whitespaces)) else { throw DXFDefinitions.invalid }
                    codes.append(code)
                    values.append(fields[i+1])
                }
            } else { throw DXFDefinitions.invalid }
        }
    }

    mutating func patch(_ data: Data,scene: Drawing,handles: [UInt64:UInt64]) throws -> Data {
        guard active else { return data }
        let invalid = Self.invalid
        var privateNodes = Set<Int>()
        for i in local.keys { privateNodes.formUnion(scene.ancestry(i)) }
        let wanted = Set(privateNodes.map { scene.blocks[$0].definition })
        var roots = [UInt64:Int]()
        var children = [Int:[UInt64:Int]]()
        for i in privateNodes {
            let b = scene.blocks[i]
            if let p = b.parent {
                guard children[p,default:[:]].updateValue(i,forKey:b.reference) == nil else { throw invalid }
            } else {
                guard roots.updateValue(i,forKey:handles[b.reference] ?? b.reference) == nil else { throw invalid }
            }
        }
        var cursor = data.startIndex
        func read() throws -> Range<Int> {
            guard cursor < data.endIndex else { throw invalid }
            let start = cursor
            let end = data[cursor...].firstIndex(of:10) ?? data.endIndex
            cursor = min(end+1,data.endIndex)
            return start..<(end > start && data[end-1] == 13 ? end-1 : end)
        }
        func text(_ range: Range<Int>) -> String {
            String(decoding:data[range],as:UTF8.self).trimmingCharacters(in:.whitespaces)
        }
        var section = "", variable = "", version = ""
        var seed: Range<Int>?, count: Range<Int>?, tableEnd: Int?, blocksEnd: Int?
        var table = false
        var row = Record(kind:"",start:0,end:0)
        var entries = [UInt64:Record](), bodies = [UInt64:[Record]](), references = [Int:Record]()
        var names = Set<String>(), used = Set<UInt64>()
        var maximum: UInt64 = 0
        var bases = [UInt64:SIMD2<Double>]()
        var originals = [Record]()
        var current: UInt64?
        func finish(_ end: Int) throws {
            row.end = end
            if section == "TABLES", row.kind == "BLOCK_RECORD", let id = row.id {
                if let j = row.codes.firstIndex(of:2) { names.insert(row.values[j].uppercased()) }
                if wanted.contains(id) { entries[id] = row }
            }
            if section == "ENTITIES", row.kind == "INSERT", let id = row.id, let i = roots[id] {
                references[i] = row
            }
            guard section == "BLOCKS" else { return }
            if row.kind == "BLOCK" {
                guard current == nil, let owner = row.hex(330) else { throw invalid }
                current = owner
                bases[owner] = try .init(row.number(10),row.number(20))
            }
            guard let owner = current else { return }
            if wanted.contains(owner) { bodies[owner,default:[]].append(row) }
            if let id = row.id, shared[id] != nil {
                guard row.hex(330) == owner else { throw invalid }
                originals.append(row)
            }
            if row.kind == "ENDBLK" { current = nil }
        }
        while cursor < data.endIndex {
            let start = cursor
            guard let code = Int(text(try read())) else { throw invalid }
            let range = try read()
            let value = text(range)
            if code == 0 {
                try finish(start)
                if value == "ENDTAB", table { tableEnd = start; table = false }
                if value == "ENDSEC" {
                    if section == "BLOCKS" { blocksEnd = start }
                    section = ""
                }
                row = Record(kind:value,start:start,end:start)
                continue
            }
            if row.kind == "SECTION", code == 2, section.isEmpty { section = value }
            if section == "HEADER" {
                if code == 9 { variable = value }
                if code == 1, variable == "$ACADVER" { version = value }
                if code == 5, variable == "$HANDSEED" { guard seed == nil else { throw invalid }; seed = range }
                continue
            }
            if row.kind == "TABLE", code == 2, value == "BLOCK_RECORD" { table = true }
            if table, row.kind == "TABLE", code == 70 { count = range }
            if code == 5 || code == 105 || (320...369).contains(code) || (390...399).contains(code) ||
                code == 1005 || code == 480 || code == 481 {
                guard let h = UInt64(value,radix:16) else { throw invalid }
                if code == 5 || code == 105 {
                    guard used.insert(h).inserted else { throw invalid }
                } else if shared[h] != nil { throw invalid }
                maximum = max(maximum,h)
            }
            if section == "BLOCKS" || row.kind == "BLOCK_RECORD" || row.kind == "INSERT" {
                guard row.codes.count < 600010 else { throw invalid }
                row.codes.append(code)
                row.values.append(value)
            }
        }
        guard ["AC1015","AC1018","AC1021","AC1024","AC1027","AC1032"].contains(version),
              let seed, let count, let tableEnd, let blocksEnd, current == nil,
              let oldCount = Int(text(count)), (0...32767).contains(oldCount),
              oldCount+privateNodes.count <= 32767,
              var next = UInt64(text(seed),radix:16), next > maximum, next < UInt64(UInt32.max),
              originals.count == shared.count, references.count == roots.count else { throw invalid }
        let eol = data[seed.upperBound] == 13 ? "\r\n" : "\n"
        func hex(_ n: UInt64) -> String { String(n,radix:16,uppercase:true) }
        func allocate() throws -> UInt64 {
            guard next < UInt64(UInt32.max), next-maximum <= 100000 else { throw invalid }
            defer { next += 1 }
            return next
        }
        var patches = [(Range<Int>,Data)]()
        var newEntries = Data(), newBodies = Data()
        var newNames = [Int:String]()
        for i in privateNodes.sorted() {
            let id = try allocate()
            let name = "OpenCAD_"+hex(id)
            guard names.insert(name.uppercased()).inserted else { throw invalid }
            newNames[i] = name
            definitions[i] = id
        }
        func plain(_ r: Record) -> Bool {
            r.values.allSatisfy { $0.utf8.allSatisfy { $0 >= 32 && $0 < 127 } } &&
            !r.codes.contains { $0 >= 1000 || $0 == 102 || $0 == 105 || (320...329).contains($0) ||
                (331...369).contains($0) || (390...399).contains($0) || $0 == 480 || $0 == 481 }
        }
        for var r in originals {
            guard plain(r), let id = r.id, let change = shared[id],
                  let owner = r.hex(330), let base = bases[owner] else { throw invalid }
            try r.transform(change,base:base)
            patches.append((r.start..<r.end,r.bytes(eol)))
        }
        for i in privateNodes.sorted() {
            let source = scene.blocks[i].definition
            guard let id = definitions[i], let name = newNames[i], let base = bases[source],
                  var entry = entries[source], entry.codes.starts(with:[5,330,100,100,2]),
                  entry.codes.dropFirst(5).allSatisfy({ [340,70,280,281].contains($0) }),
                  entry.hex(340) ?? 0 == 0,
                  let records = bodies[source], records.first?.kind == "BLOCK", records.last?.kind == "ENDBLK"
            else { throw invalid }
            try entry.set(5,hex(id))
            try entry.set(2,name)
            newEntries.append(entry.bytes(eol))
            var pending = Set(local[i]?.keys.map { $0 } ?? [])
            for var r in records {
                guard plain(r), let old = r.id, r.hex(330) == source,
                      r.codes.starts(with:[5,330,100,8,100]), r.values[2] == "AcDbEntity",
                      r.codes.filter({ $0 == 330 }).count == 1 else { throw invalid }
                switch r.kind {
                case "BLOCK":
                    guard try r.number(70) == 0 else { throw invalid }
                    try r.set(2,name)
                    try r.set(3,name)
                case "INSERT":
                    _ = try DXFInsert(codes:r.codes,values:r.values,range:r.start..<r.end)
                    if let child = children[i]?[old], let childName = newNames[child] {
                        try r.set(2,childName)
                    }
                case "LINE","CIRCLE","ARC","ELLIPSE","LWPOLYLINE","3DFACE","ENDBLK": break
                default: throw invalid
                }
                if let change = local[i]?[old] ?? shared[old] {
                    try r.transform(change,base:base)
                    pending.remove(old)
                }
                let fresh = try allocate()
                members[i,default:[:]][old] = fresh
                try r.set(5,hex(fresh))
                try r.set(330,hex(id))
                newBodies.append(r.bytes(eol))
                guard newBodies.count <= 64000000 else { throw invalid }
            }
            guard pending.isEmpty else { throw invalid }
        }
        for (i,var r) in references {
            guard plain(r), let name = newNames[i] else { throw invalid }
            _ = try DXFInsert(codes:r.codes,values:r.values,range:r.start..<r.end)
            try r.set(2,name)
            patches.append((r.start..<r.end,r.bytes(eol)))
        }
        if !privateNodes.isEmpty {
            patches.append((seed,Data(hex(next).utf8)))
            patches.append((count,Data(String(oldCount+privateNodes.count).utf8)))
            patches.append((tableEnd..<tableEnd,newEntries))
            patches.append((blocksEnd..<blocksEnd,newBodies))
        }
        var result = Data()
        cursor = data.startIndex
        for (range,bytes) in patches.sorted(by:{ $0.0.lowerBound < $1.0.lowerBound }) {
            guard range.lowerBound >= cursor else { throw invalid }
            result.append(data[cursor..<range.lowerBound])
            result.append(bytes)
            cursor = range.upperBound
        }
        result.append(data[cursor...])
        return result
    }
}
