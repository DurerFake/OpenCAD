import SwiftUI

struct AttributeEditor: View {
    let drawing: Drawing
    let label: CADLabel
    let id: UInt64
    let block: Int
    let commit: (Edit) -> Void
    @State private var value = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let matches = drawing.labels.filter { $0.attributeID == id }
        let locked = matches.contains { !drawing.editable($0.layer,block:$0.block) }
        let valid = AttributeChange.valid(value)
        NavigationStack {
            Form {
                Section("属性") {
                    LabeledContent("名称",value:label.attributeTag ?? "")
                    LabeledContent("图层",value:label.layer)
                    LabeledContent("当前值",value:label.text)
                    TextField("新值",text:$value).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                Section {
                    if locked {
                        Text("属性或所属图块的图层已锁定。").foregroundStyle(.orange)
                    } else if matches.count > 1 {
                        Text("这条属性由 \(matches.count) 个实例共用，保存将更新所有引用。").foregroundStyle(.orange)
                    } else {
                        Text("仅更新当前实例的属性值。")
                    }
                    if !valid {
                        Text("请输入 1 至 255 字节的单行文字，去掉首尾空白、反斜杠和 CAD 控制码。")
                    }
                    Text("修改自动保存在本机，可撤销。旧版图纸沿用原代码页或使用 Unicode 转义。编码后超过 255 字节将保留本机修改并阻止导出。")
                }.font(.footnote)
            }
            .navigationTitle("编辑图块属性").navigationBarTitleDisplayMode(.inline)
            .onAppear { value = label.text }
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button(matches.count > 1 ? "全部保存" : "保存") {
                        let change = AttributeChange(id:id,owner:drawing.blocks[block].reference,
                                                     tag:label.attributeTag ?? "",value:value)
                        commit(Edit(attribute:change))
                    }.disabled(!valid || locked || value == label.text)
                }
            }
        }
    }
}
