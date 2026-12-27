import Foundation

struct PropertyChange: Codable {
    var object: UInt64?
    let layer: String
    var rgb: UInt32?
    var locked = false
    var create = false
    var aci: Int?

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.utf16.count <= 255 &&
        name == name.trimmingCharacters(in:.whitespacesAndNewlines) &&
        name.rangeOfCharacter(from:.controlCharacters.union(CharacterSet(charactersIn:"<>/\\\":;?*|=,\u{60}"))) == nil
    }
}

extension Drawing {
    func supportsProperties(_ line: Segment) -> Bool {
        guard line.id != 0, line.block == nil, line.a.z == line.b.z else { return false }
        switch line.kind {
        case "LINE","CIRCLE","ARC": return true
        default: return polylines[line.id] != nil
        }
    }

    func applyProperties(_ change: PropertyChange) throws {
        let name = change.layer
        let old = layerInfo[name]
        let invalid = CADFailure(reason:"无法应用属性，请检查对象、图层名称和锁定状态。")
        guard change.rgb ?? 0 <= 0xffffff else { throw invalid }
        if let id = change.object {
            guard !change.create, editable(name), old != nil || lines.contains(where:{ $0.layer == name }) else { throw invalid }
            let indices = lines.indices.filter { lines[$0].id == id }
            guard let first = indices.first, indices.allSatisfy({
                let s = lines[$0]
                return supportsProperties(s) && editable(s.layer) && s.a.z == lines[first].a.z
            }) else { throw invalid }
            for i in indices {
                lines[i].layer = name
                lines[i].rgb = change.rgb
            }
            polylines[id]?.layer = name
            polylines[id]?.rgb = change.rgb
            return
        }
        guard let rgb = change.rgb else { throw invalid }
        if change.create {
            guard PropertyChange.validName(name),
                  !layerInfo.keys.contains(where:{ $0.caseInsensitiveCompare(name) == .orderedSame }),
                  !lines.contains(where:{ $0.layer.caseInsensitiveCompare(name) == .orderedSame }) else { throw invalid }
        } else {
            guard old != nil || lines.contains(where:{ $0.layer == name }) else { throw invalid }
        }
        layerInfo[name] = LayerInfo(rgb:rgb,off:old?.off ?? false,frozen:old?.frozen ?? false,locked:change.locked)
    }
}
