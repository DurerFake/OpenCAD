import SwiftUI

struct PropertyTarget: Identifiable {
    let id = UUID()
    let line: Segment?
}

struct PropertiesPanel: View {
    let drawing: Drawing
    let line: Segment?
    let dwg: Bool
    let commit: (PropertyChange) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var layer = ""
    @State private var name = ""
    @State private var create = false
    @State private var locked = false
    @State private var inherit = true
    @State private var aci: Int?
    @State private var rgb: UInt32 = 0xffffff

    private func resetColor() {
        aci = nil
        let info = drawing.layerInfo[layer]
        locked = !create && info?.locked == true
        rgb = create ? 0xffffff : (info?.rgb ?? 0xffffff)
    }

    private var color: Binding<Color> {
        Binding(get:{
            Color(.sRGB,red:Double(rgb >> 16)/255,green:Double(rgb >> 8 & 255)/255,blue:Double(rgb & 255)/255)
        },set:{ value in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(value).getRed(&r,green:&g,blue:&b,alpha:&a) else { return }
            func channel(_ x: CGFloat) -> UInt32 { UInt32((min(1,max(0,x))*255).rounded()) }
            aci = nil
            rgb = (channel(r) << 16) | (channel(g) << 8) | channel(b)
        })
    }

    private var valid: Bool {
        if create {
            return PropertyChange.validName(name) && !drawing.layers.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
        guard !layer.isEmpty else { return false }
        if let line { return drawing.editable(layer) && (layer != line.layer || line.rgb != (inherit ? nil : rgb)) }
        let info = drawing.layerInfo[layer]
        return info?.rgb != rgb || info?.locked != locked
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let line {
                        LabeledContent("对象",value:line.kind + " · " + String(line.id,radix:16).uppercased())
                    } else {
                        Toggle("新建图层",isOn:$create).onChange(of:create) { _ in resetColor() }
                    }
                    if create {
                        TextField("唯一图层名称",text:$name)
                        if !name.isEmpty && !valid { Text("名称重复或含禁用字符").foregroundStyle(.red) }
                    } else {
                        Picker("图层",selection:$layer) {
                            if layer.isEmpty { Text("选择图层").tag("") }
                            ForEach(drawing.layers,id:\.self) { item in
                                Text(item + (drawing.editable(item) ? "" : " · 已锁定")).tag(item)
                            }
                        }.onChange(of:layer) { _ in if line == nil { resetColor() } }
                    }
                    if line == nil {
                        Toggle("锁定图层",isOn:$locked)
                    } else {
                        Toggle("随图层颜色",isOn:$inherit)
                    }
                    if line == nil || !inherit {
                        if dwg {
                            NavigationLink {
                                HatchPalette(selected:aci,layerRGB:nil) { index in
                                    aci = index
                                    rgb = oc_aci_rgb(UInt32(index))
                                }
                            } label: {
                                LabeledContent("ACI 索引色",value:aci.map { "ACI \($0)" } ?? "选择")
                            }
                        }
                        ColorPicker("颜色",selection:color,supportsOpacity:false)
                        Text(String(format:"#%06X",rgb)).font(.body.monospaced())
                    } else {
                        Label("随图层更新",systemImage:"circle.fill").foregroundStyle(LayerInfo.color(drawing.layerInfo[layer]?.rgb ?? 0xffffff))
                    }
                } footer: {
                    Text(dwg ? "部分 R2000 DWG 可导出已有图层的颜色与锁定状态，以及对象换层和颜色。新建图层或无法匹配 ACI 的颜色仅保存在本机。" : "自动保存到本机，可撤销。部分 2007 及以后的文本 DXF 可导出属性。")
                }
            }.navigationTitle(line == nil ? "图层管理" : "对象属性")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("保存") {
                        let change = PropertyChange(object:line?.id,layer:create ? name : layer,
                                                    rgb:line != nil && inherit ? nil : rgb,locked:locked,create:create,
                                                    aci:line != nil && inherit ? nil : aci)
                        dismiss()
                        commit(change)
                    }.disabled(!valid)
                }
            }.onAppear {
                layer = line?.layer ?? drawing.layers.first ?? ""
                create = drawing.layers.isEmpty
                resetColor()
                inherit = line?.rgb == nil
                if let value = line?.rgb { rgb = value }
            }
        }
    }
}
