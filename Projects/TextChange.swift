import Foundation

struct TextChange: Codable, Identifiable {
    let id: UInt64
    let before: String
    let value: String

    static var invalid: CADFailure {
        CADFailure(reason:"请检查文字编号、原文和图层锁定状态。只支持 1 至 255 字节的普通单行文字，不支持字段、控制码或首尾空白。")
    }

    static func replacing(_ label: CADLabel,find: String,with replacement: String) -> TextChange? {
        guard let id = label.textID, !find.isEmpty, replacement.utf8.count <= 255,
              AttributeChange.valid(label.text) else { return nil }
        let value = label.text.replacingOccurrences(of:find,with:replacement)
        guard value != label.text, AttributeChange.valid(value) else { return nil }
        return TextChange(id:id,before:label.text,value:value)
    }

    static func apply(_ changes: [TextChange],to d: Drawing) throws {
        guard d.layoutID == 0, (1...10000).contains(changes.count) else { throw invalid }
        var pending = [UInt64:TextChange]()
        for change in changes {
            guard change.id != 0, AttributeChange.valid(change.before), AttributeChange.valid(change.value),
                  pending.updateValue(change,forKey:change.id) == nil else { throw invalid }
        }
        var updates = [(Int,String)]()
        for (i,label) in d.labels.enumerated() {
            guard let id = label.textID, let change = pending[id] else { continue }
            guard label.text == change.before, label.block == nil, label.attributeTag == nil,
                  d.editable(label.layer) else { throw invalid }
            updates.append((i,change.value))
        }
        guard updates.count == changes.count,
              Set(updates.compactMap { d.labels[$0.0].textID }).count == changes.count else { throw invalid }
        for (i,value) in updates { d.labels[i].text = value }
    }
}
