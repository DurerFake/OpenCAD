import SwiftUI

struct AttributeList: View {
    let drawing: Drawing
    let locate: (CADLabel) -> Void

    var body: some View {
        let indices = drawing.labels.indices.filter { drawing.labels[$0].attributeTag != nil }
        let groups = Dictionary(grouping:indices) { drawing.labels[$0].block ?? -1 }
        List {
            ForEach(groups.keys.sorted(),id:\.self) { index in
                Section(index < 0 ? "布局属性" : "图块 " + drawing.referencePath(index)
                    .map { String($0,radix:16,uppercase:true) }.joined(separator:" / ")) {
                    ForEach(groups[index] ?? [],id:\.self) { i in
                        let label = drawing.labels[i]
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
                        }
                    }
                }
            }
        }
        .navigationTitle("图块属性").navigationBarTitleDisplayMode(.inline)
    }
}
