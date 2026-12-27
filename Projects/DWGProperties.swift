import Foundation

enum DWGProperties {
    static func patch(_ data: Data,scene: Drawing,changes: [PropertyChange],
                      handles: [UInt64:UInt64],additions: [Segment]) throws -> Data {
        var objects = [UInt64:PropertyChange]()
        var layers = [String:PropertyChange]()
        for change in changes {
            guard !change.create else {
                throw CADFailure(reason:"新建图层暂不能写回 DWG，图层与编辑已保存在本机。")
            }
            if let id = change.object { objects[id] = change }
            else { layers[change.layer] = change }
        }
        for line in additions where line.rgb != nil && objects[line.id] == nil {
            objects[line.id] = PropertyChange(object:line.id,layer:line.layer,rgb:line.rgb)
        }
        guard !objects.isEmpty || !layers.isEmpty else { return data }
        let invalid = CADFailure(reason:"无法核对 DWG 图层、对象属性或关联。仅支持部分 R2000 图纸的已有图层，已保留本地修改。")
        guard data.count > 20, data.starts(with:Data("AC1015".utf8)), objects.count+layers.count <= 10000 else { throw invalid }
        let page = Int(data[19])+256*Int(data[20])
        var names = [UnsafeMutablePointer<CChar>]()
        defer { for name in names { free(name) } }
        var updates = [OCStyleUpdate]()
        func append(_ id: UInt64,_ name: String,_ rgb: UInt32?,_ aci: Int?,preserve: Bool,locked: Bool = false) throws {
            guard scene.baseLayerInfo[name] != nil, !name.utf8.contains(0) else { throw invalid }
            let index: UInt32
            if preserve && aci == nil { index = 257 }
            else if let rgb {
                if let aci, (1...255).contains(aci), oc_aci_rgb(UInt32(aci)) == rgb { index = UInt32(aci) }
                else if let match = (1...255).first(where:{ oc_aci_rgb(UInt32($0)) == rgb }) { index = UInt32(match) }
                else { throw CADFailure(reason:"R2000 DWG 无法精确表示此颜色。请在属性中选择 ACI 索引色或随图层。") }
            } else { index = 256 }
            var bytes = try CADText.legacy(name,page:page)
            bytes.append(0)
            guard let storage = bytes.withUnsafeBytes({ (raw: UnsafeRawBufferPointer) in strdup(raw.bindMemory(to:CChar.self).baseAddress!) }) else { throw invalid }
            names.append(storage)
            updates.append(OCStyleUpdate(handle:id,layer:UnsafePointer(storage),color:index,locked:locked ? 1 : 0))
        }
        for (name,change) in layers {
            guard let info = scene.layerInfo[name] else { throw invalid }
            try append(0,name,info.rgb,change.aci,preserve:scene.baseLayerInfo[name]?.rgb == info.rgb,locked:info.locked)
        }
        var originals = [UInt64:Segment]()
        for line in scene.base where objects[line.id] != nil { originals[line.id] = line }
        for line in scene.lines {
            guard let change = objects.removeValue(forKey:line.id) else { continue }
            guard line.id != 0, scene.supportsProperties(line) else { throw invalid }
            let same = originals[line.id].map { $0.rgb == line.rgb } ?? false
            try append(handles[line.id] ?? line.id,line.layer,line.rgb,change.aci,preserve:same)
        }
        guard objects.isEmpty else { throw invalid }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:url) }
        try data.write(to:url,options:.atomic)
        var storage: UnsafeMutablePointer<UInt8>?
        var length = 0
        let status = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            updates.withUnsafeBufferPointer { list in
                oc_style_dwg(url.path,bytes.bindMemory(to:UInt8.self).baseAddress,bytes.count,
                             list.baseAddress,list.count,&storage,&length)
            }
        }
        guard status == 0, let storage else { throw invalid }
        return Data(bytesNoCopy:storage,count:length,deallocator:.free)
    }
}
