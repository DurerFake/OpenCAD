import Foundation

enum DWGProperties {
    // The DWG layer table stores legacy bytes. Reuse the same spelling
    // for the table, new entities and the later style pass.
    static func layerName(_ name: String,in data: Data) throws -> UnsafeMutablePointer<CChar> {
        let invalid = CADFailure(reason:"无法按原 DWG 代码页写入图层名。")
        guard data.count > 20, !name.utf8.contains(0) else { throw invalid }
        let page = Int(data[19])+256*Int(data[20])
        var bytes = try CADText.legacy(name,page:page)
        bytes.append(0)
        guard let storage = bytes.withUnsafeBytes({ (raw: UnsafeRawBufferPointer) in strdup(raw.bindMemory(to:CChar.self).baseAddress!) }) else { throw invalid }
        return storage
    }

    static func patch(_ data: Data,scene: Drawing,changes: [PropertyChange],
                      handles: [UInt64:UInt64],additions: [Segment],creating: Bool = false) throws -> Data {
        var objects = [UInt64:PropertyChange]()
        var layers = [String:PropertyChange]()
        let created = Set(changes.filter { $0.create }.map { $0.layer })
        for change in changes {
            if let id = change.object {
                if !creating { objects[id] = change }
            } else if created.contains(change.layer) == creating {
                layers[change.layer] = change
            }
        }
        for line in additions where !creating && line.rgb != nil && objects[line.id] == nil {
            objects[line.id] = PropertyChange(object:line.id,layer:line.layer,rgb:line.rgb)
        }
        guard !objects.isEmpty || !layers.isEmpty else { return data }
        let invalid = CADFailure(reason:"无法核对 DWG 图层、对象属性或关联。仅支持部分 R2000 图纸的图层编辑，已保留本地修改。")
        guard data.count > 20, data.starts(with:Data("AC1015".utf8)), objects.count+layers.count <= 10000 else { throw invalid }
        guard !creating || (layers.count <= 4096 && created.allSatisfy({ PropertyChange.validName($0) && scene.baseLayerInfo[$0] == nil })) else { throw invalid }
        var names = [UnsafeMutablePointer<CChar>]()
        defer { for name in names { free(name) } }
        var updates = [OCStyleUpdate]()
        func append(_ id: UInt64,_ name: String,_ rgb: UInt32?,_ aci: Int?,preserve: Bool,locked: Bool = false) throws {
            guard scene.baseLayerInfo[name] != nil || created.contains(name), !name.utf8.contains(0) else { throw invalid }
            let index: UInt32
            if preserve && aci == nil { index = 257 }
            else if let rgb {
                if let aci, (1...255).contains(aci), oc_aci_rgb(UInt32(aci)) == rgb { index = UInt32(aci) }
                else if let match = (1...255).first(where:{ oc_aci_rgb(UInt32($0)) == rgb }) { index = UInt32(match) }
                else { throw CADFailure(reason:"R2000 DWG 无法精确表示此颜色。请在属性中选择 ACI 索引色或随图层。") }
            } else { index = 256 }
            let storage = try layerName(name,in:data)
            names.append(storage)
            updates.append(OCStyleUpdate(handle:id,layer:UnsafePointer(storage),color:index,locked:locked ? 1 : 0))
        }
        for name in layers.keys.sorted() {
            guard let change = layers[name], let info = scene.layerInfo[name] else { throw invalid }
            try append(0,name,info.rgb,change.aci,preserve:scene.baseLayerInfo[name]?.rgb == info.rgb,locked:info.locked)
        }
        if !objects.isEmpty {
            var originals = [UInt64:Segment]()
            for line in scene.base where objects[line.id] != nil { originals[line.id] = line }
            for line in scene.lines {
                guard let change = objects.removeValue(forKey:line.id) else { continue }
                guard line.id != 0, scene.supportsProperties(line) else { throw invalid }
                let same = originals[line.id].map { $0.rgb == line.rgb } ?? false
                try append(handles[line.id] ?? line.id,line.layer,line.rgb,change.aci,preserve:same)
            }
            guard objects.isEmpty else { throw invalid }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:url) }
        try data.write(to:url,options:.atomic)
        var storage: UnsafeMutablePointer<UInt8>?
        var length = 0
        let status = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            updates.withUnsafeBufferPointer { list in
                if creating {
                    return oc_create_layers_dwg(url.path,bytes.bindMemory(to:UInt8.self).baseAddress,bytes.count,
                                                list.baseAddress,list.count,&storage,&length)
                }
                return oc_style_dwg(url.path,bytes.bindMemory(to:UInt8.self).baseAddress,bytes.count,
                             list.baseAddress,list.count,&storage,&length)
            }
        }
        guard status == 0, let storage else { throw invalid }
        return Data(bytesNoCopy:storage,count:length,deallocator:.free)
    }
}
