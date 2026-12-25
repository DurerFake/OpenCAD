import SwiftUI

struct TextPanel: View {
    let drawing: Drawing
    let commit: (Edit) -> Void
    let locate: (CADLabel) -> Void
    @State private var find = ""
    @State private var replacement = ""
    @State private var batch = false
    @State private var chosen = Set<Int>()
    @Environment(\.dismiss) private var close

    private func change(_ index: Int) -> TextChange? {
        let label = drawing.labels[index]
        guard drawing.editable(label.layer) else { return nil }
        return TextChange.replacing(label,find:find,with:replacement)
    }

    private func row(_ i: Int) -> some View {
        let label = drawing.labels[i]
        let locked = !drawing.editable(label.layer)
        return HStack {
            Button { locate(label) } label: {
                Image(systemName:"scope").frame(width:36,height:44)
            }.buttonStyle(.borderless).accessibilityLabel("定位文字")
            VStack(alignment:.leading,spacing:4) {
                Text(label.layer + " · #" + String(label.textID ?? 0,radix:16,uppercase:true))
                    .font(.caption).foregroundStyle(.secondary)
                if label.mtextWidth != nil { Text("多行文字").font(.caption).foregroundStyle(.secondary) }
                Text(label.displayText)
                if locked { Text("图层已锁定").font(.caption).foregroundStyle(.orange) }
                else if batch {
                    if let next = change(i) {
                        Label(next.value,systemImage:"arrow.turn.down.right").foregroundStyle(.mint)
                    } else { Text("无变化或结果无效").font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer()
            if batch {
                Button {
                    if !chosen.insert(i).inserted { chosen.remove(i) }
                } label: {
                    Image(systemName:chosen.contains(i) ? "checkmark.circle.fill" : "circle")
                        .frame(width:44,height:44)
                }.buttonStyle(.borderless).disabled(change(i) == nil || (!chosen.contains(i) && chosen.count >= 10000))
                    .accessibilityLabel(chosen.contains(i) ? "取消选择" : "选择文字")
            } else if !locked && label.accepts(label.text) {
                NavigationLink {
                    SingleTextEditor(label:label,commit:commit)
                } label: { Image(systemName:"pencil").accessibilityLabel("编辑文字") }
                .frame(width:58)
            }
        }
    }

    var body: some View {
        let indices = drawing.labels.indices.filter { i in
            let label = drawing.labels[i]
            return label.textID != nil && (find.isEmpty || label.displayText.contains(find))
        }
        NavigationStack {
            List {
                Section {
                    Picker("方式",selection:$batch) {
                        Text("单条修改").tag(false)
                        Text("批量替换").tag(true)
                    }.pickerStyle(.segmented)
                    TextField("查找原文，区分大小写",text:$find)
                    if batch {
                        TextField("替换为，留空删除匹配部分",text:$replacement)
                        Button(chosen.isEmpty ? "选择可替换项（最多一万条）" : "取消全选") {
                            if chosen.isEmpty {
                                chosen = Set(indices.lazy.filter { self.change($0) != nil }.prefix(10000))
                            } else { chosen.removeAll() }
                        }.disabled(find.isEmpty)
                    }
                } footer: {
                    Text("仅列出模型空间独立的单行和多行文字，包括隐藏图层。点准星定位。字段、控制码和锁定图层不可编辑。")
                }
                Section("匹配 \(indices.count) 条") {
                    ForEach(indices,id:\.self) { i in row(i) }
                }
            }
            .navigationTitle("文字编辑与替换").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("关闭") { close() } }
                ToolbarItem(placement:.confirmationAction) {
                    if batch {
                        Button("替换 \(chosen.count) 条") {
                            let changes = chosen.sorted().compactMap { change($0) }
                            if changes.count == chosen.count { commit(Edit(textChanges:changes)) }
                        }.disabled(chosen.isEmpty)
                    }
                }
            }
            .onChange(of:batch) { _ in chosen.removeAll() }
            .onChange(of:find) { _ in chosen.removeAll() }
            .onChange(of:replacement) { _ in chosen.removeAll() }
            .autocorrectionDisabled().textInputAutocapitalization(.never)
        }
    }
}

private struct SingleTextEditor: View {
    let label: CADLabel
    let commit: (Edit) -> Void
    @State private var value = ""

    var body: some View {
        Form {
            Section("原文") {
                Text(label.text)
                LabeledContent("图层",value:label.layer)
                LabeledContent("插入点",value:String(format:"%.3f, %.3f, %.3f",label.position.x,label.position.y,label.position.z))
            }
            Section("新文字") {
                if label.mtextWidth != nil {
                    TextEditor(text:$value).frame(minHeight:156).accessibilityLabel("多行文字")
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Text("回车分段，保留原文框宽度。最多 256 行。").font(.caption)
                } else {
                    TextField("文字",text:$value,axis:.vertical).lineLimit(1...4)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                Text("\(value.utf8.count) / \(label.mtextWidth == nil ? 255 : MText.limit) 字节").font(.caption)
                if !label.accepts(value) {
                    Text(TextChange.invalid.reason).foregroundStyle(.orange)
                } else {
                    Text(value).font(.title3)
                }
            }
            Text("保留原位置和样式。修改自动保存在本机，导出副本前会复核编码和图元。").font(.footnote)
        }
        .navigationTitle("修改文字")
        .onAppear { value = label.text }
        .toolbar {
            ToolbarItem(placement:.confirmationAction) {
                Button("保存") {
                    if let id = label.textID {
                        commit(Edit(textChanges:[TextChange(id:id,before:label.text,value:value)]))
                    }
                }.disabled(!label.accepts(value) || value == label.text)
            }
        }
    }
}
