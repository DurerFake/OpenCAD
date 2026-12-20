import SwiftUI

struct AttributeList: View {
    let drawing: Drawing
    let commit: (Edit) -> Void
    let locate: (CADLabel) -> Void

    @State private var editing: Target?

    private struct Target: Identifiable {
        let id: UInt64
        let label: CADLabel
        let block: Int
    }

    var body: some View {
        let indices = drawing.labels.indices.filter { drawing.labels[$0].attributeTag != nil }
        let groups = Dictionary(grouping:indices) { drawing.labels[$0].block ?? -1 }
        List {
            ForEach(groups.keys.sorted(),id:\.self) { index in
                Section(index < 0 ? "布局属性" : "图块 " + drawing.referencePath(index)
                    .map { String($0,radix:16,uppercase:true) }.joined(separator:" / ")) {
                    ForEach(groups[index] ?? [],id:\.self) { i in
                        let label = drawing.labels[i]
                        HStack {
                            Button {
                                locate(label)
                            } label: {
                                HStack {
                                    VStack(alignment:.leading) {
                                        Text(label.attributeTag ?? "").font(.caption).foregroundStyle(.secondary)
                                        Text(label.text).foregroundStyle(.primary)
                                    }
                                    Spacer()
                                    Text(label.layer).font(.caption).foregroundStyle(.secondary)
                                    Image(systemName:"scope")
                                }
                            }.buttonStyle(.borderless)
                            if let id = label.attributeID, let block = label.block, drawing.layoutID == 0 {
                                Button {
                                    editing = Target(id:id,label:label,block:block)
                                } label: {
                                    Image(systemName:"pencil").frame(width:44,height:44)
                                }.buttonStyle(.borderless).accessibilityLabel("编辑属性")
                            } else {
                                Image(systemName:"lock").foregroundStyle(.secondary).accessibilityLabel("只读属性")
                            }
                        }
                    }
                }
            }
        }
        .sheet(item:$editing) { target in
            AttributeEditor(drawing:drawing,label:target.label,id:target.id,block:target.block) { edit in
                editing = nil
                commit(edit)
            }
        }
        .navigationTitle("图块属性").navigationBarTitleDisplayMode(.inline)
    }
}
