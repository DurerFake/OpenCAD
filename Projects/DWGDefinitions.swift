import Foundation
import simd

extension DXFDefinitions {
    // The first DWG pass already applied the shared transforms. Copy the
    // selected paths from the outside in, then apply their residual edits.
    mutating func isolateDWG(_ input: Data,scene: Drawing,handles: [UInt64:UInt64]) throws -> Data {
        guard !local.isEmpty else { return input }
        let invalid = CADFailure(reason:"无法安全拆分此 DWG 的图块定义，已保留本机修改。")
        var nodes = Set<Int>()
        for i in local.keys { nodes.formUnion(scene.ancestry(i)) }
        guard nodes.count <= 256, nodes.count <= 512000000/max(1,input.count) else { throw invalid }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:file) }
        var data = input
        var parts = [OCBlockPart](repeating:OCBlockPart(),count:10000)
        for i in nodes.sorted() {
            let b = scene.blocks[i]
            let reference: UInt64?
            if let parent = b.parent { reference = members[parent]?[b.reference] }
            else { reference = handles[b.reference] ?? b.reference }
            guard let ref = reference.flatMap({ UInt32(exactly:$0) }),
                  let def = UInt32(exactly:b.definition) else { throw invalid }
            try data.write(to:file,options:.atomic)
            var used = 0, length = 0
            var first: UInt32 = 0
            var output: UnsafeMutablePointer<UInt8>?
            let status = data.withUnsafeBytes { (buf:UnsafeRawBufferPointer) in
                parts.withUnsafeMutableBufferPointer { p in
                    oc_clone_dwg(file.path,buf.bindMemory(to:UInt8.self).baseAddress,buf.count,
                                 ref,def,p.baseAddress,p.count,&used,&first,&output,&length)
                }
            }
            guard status == 0, let output else { throw invalid }
            data = Data(bytesNoCopy:output,count:length,deallocator:.free)
            definitions[i] = UInt64(first)
            var ids = [UInt64:UInt64]()
            for part in parts.prefix(used) {
                guard ids.updateValue(part.new_id,forKey:part.old_id) == nil else { throw invalid }
            }
            members[i] = ids
        }
        var children = [Int:[UInt64:Int]]()
        for (i,b) in scene.blocks.enumerated() {
            if let parent = b.parent, nodes.contains(parent) {
                guard children[parent,default:[:]].updateValue(i,forKey:b.reference) == nil else { throw invalid }
            }
        }
        var edits = [OCAddition]()
        for (i,changes) in local {
            for (id,desired) in changes {
                guard let target = members[i]?[id], let owner = definitions[i] else { throw invalid }
                let common = shared[id] ?? matrix_identity_double3x3
                guard abs(common.determinant)>1e-15 else { throw invalid }
                var entry = OCAddition()
                entry.target = target
                let delta: simd_double3x3
                if let child = children[i]?[id] {
                    entry.kind = 4
                    entry.parent = definitions[child] ?? scene.blocks[child].definition
                    delta = common.inverse * desired
                } else {
                    entry.kind = 5
                    entry.parent = owner
                    delta = desired * common.inverse
                }
                entry.a = OCPoint(x:delta.columns.2.x,y:delta.columns.2.y,z:0)
                entry.b = OCPoint(x:delta.columns.0.x,y:delta.columns.0.y,z:0)
                edits.append(entry)
            }
        }
        try data.write(to:file,options:.atomic)
        var first: UInt32 = 0
        return try DWGLinePatch.apply(data,source:file,changed:[:],
                                      additions:edits.sorted { $0.target < $1.target },first:&first)
    }
}
