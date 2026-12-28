import SwiftUI

struct HatchPanel: View {
    let item: Project
    let path: Polyline
    let paths: [UInt64:Polyline]
    let commit: (HatchChange) -> Void
    let circles: [UInt64:CADCircle]
    let region: HatchRegion?
    let automatic: Bool
    let existing: Bool
    let imported: Bool
    let dwg: Bool
    let layerRGB: UInt32?
    @State private var spec: HatchSpec
    @State private var preview: Drawing?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(item: Project, region: HatchRegion, drawing: Drawing, dwg: Bool, commit: @escaping (HatchChange) -> Void) {
        self.region = region
        let path = region.path
        automatic = region.holes != nil
        self.item = item
        imported = false
        self.dwg = dwg
        layerRGB = drawing.layerInfo[path.layer]?.rgb
        self.path = path
        var candidates = drawing.fillPaths().filter { drawing.owners[$0.key] == nil }
        for shape in region.generated { candidates[shape.id] = shape }
        paths = candidates
        circles = drawing.circles
        self.commit = commit
        existing = drawing.hatchSpecs[path.id] != nil
        var initial = drawing.hatchSpecs[path.id] ?? HatchSpec()
        if !existing, let holes = region.holes {
            initial.style = .solid
            initial.holes = holes
            if !holes.isEmpty { initial.islandMode = .outer }
        }
        if dwg, !existing, let layerRGB { initial.selectColor(256,layerRGB:layerRGB) }
        _spec = State(initialValue:initial)
    }

    init(item: Project, source: ImportedFill, drawing: Drawing, dwg: Bool, commit: @escaping (HatchChange) -> Void) {
        self.item = item
        region = nil
        imported = true
        automatic = false
        self.dwg = dwg
        layerRGB = drawing.layerInfo[source.outer.layer]?.rgb
        path = source.outer
        paths = source.loops
        circles = [:]
        self.commit = commit
        existing = drawing.hatchSpecs[source.id] != nil
        _spec = State(initialValue:drawing.hatchSpecs[source.id] ?? source.spec)
    }

    private func refresh() {
        preview = nil
        error = nil
        do {
            let scene = Drawing()
            try scene.addHatch(spec.build(path,in:paths))
            scene.lines = try path.geometry().edges
            for id in spec.holes {
                if let hole = paths[id] { scene.lines += try hole.geometry().edges }
            }
            scene.fit()
            preview = scene
        } catch { self.error = error.localizedDescription }
    }

    private func field(_ name: String,_ number: Binding<Double>) -> some View {
        HStack {
            Text(name)
            TextField(name,value:number,format:.number).keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
        }
    }

    private func color(_ rgb: Binding<UInt32?>, fallback: UInt32, primary: Bool = false) -> Binding<Color> {
        Binding(get:{
            let v = rgb.wrappedValue ?? fallback
            return Color(.sRGB,red:Double(v >> 16 & 255)/255,green:Double(v >> 8 & 255)/255,blue:Double(v & 255)/255)
        },set:{ value in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(value).getRed(&r,green:&g,blue:&b,alpha:&a) else { return }
            func channel(_ x: CGFloat) -> UInt32 { UInt32((min(1,max(0,x))*255).rounded()) }
            let selected = (channel(r) << 16) | (channel(g) << 8) | channel(b)
            rgb.wrappedValue = selected
            if primary && spec.style == .gradient && spec.gradientTint != nil { spec.lastRGB = nil }
            if layerRGB != nil && primary {
                spec.colorIndex = dwg ? (1...255).first { oc_aci_rgb(UInt32($0)) == selected } : nil
            }
        })
    }

    private var candidates: [Polyline] {
        paths.values.filter { $0.closed && $0.id != path.id && $0.z == path.z }.sorted { $0.id < $1.id }
    }

    private func origin(_ axis: Int) -> Binding<Double> {
        Binding(get:{ spec.patternOrigin?[axis] ?? 0 },set:{ value in
            var point = spec.patternOrigin ?? .zero
            point[axis] = value
            spec.patternOrigin = point == .zero ? nil : point
        })
    }

    @ViewBuilder private var patternControls: some View {
        if spec.style == .pat {
            NavigationLink("选择或导入 PAT 图案") {
                PatternBrowser(item:item) { entry in spec.pattern = entry.definition }
            }
            field("比例",$spec.scale)
            TextEditor(text:$spec.pattern).font(.caption.monospaced()).frame(height:85)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            Text("可编辑当前图案的定义行。多图案文件请从图案库选择。").font(.caption)
        }
        if spec.style == .pat || spec.style == .lines || spec.style == .grid {
            DisclosureGroup("图案原点") {
                field("X",origin(0))
                field("Y",origin(1))
                Button("对齐到外框首顶点") { spec.patternOrigin = path.vertices.first?.point }
                Button("恢复世界坐标原点") { spec.patternOrigin = nil }
                Text("在角度和比例生效后，按图纸坐标平移图案。边界不动。").font(.caption)
            }
        }
    }

    @ViewBuilder private var gradientControls: some View {
        Picker("渐变图案",selection:Binding(get:{ spec.gradientPreset ?? .linear },
                                           set:{ spec.gradientPreset = $0 })) {
            ForEach(GradientPreset.allCases,id:\.self) { Text($0.title).tag($0) }
        }
        LabeledContent("中心偏移",value:String(format:"%.0f%%",(spec.gradientShift ?? 0)*100))
        Slider(value:Binding(get:{ spec.gradientShift ?? 0 },set:{ spec.gradientShift = $0 }),
               in:0...1,step:0.01).accessibilityLabel("渐变中心偏移")
        Toggle("单色明暗渐变",isOn:Binding(get:{ spec.gradientTint != nil },set:{ enabled in
            if enabled {
                spec.gradientTint = 0.8
                spec.lastRGB = nil
            } else {
                spec.lastRGB = spec.lastRGB ?? HatchSpec.tinted(spec.firstRGB ?? 0x19387a,spec.gradientTint ?? 0.8)
                spec.gradientTint = nil
            }
        }))
        if let tint = spec.gradientTint {
            LabeledContent("明暗",value:String(format:"%.0f%%",tint*100))
            Slider(value:Binding(get:{ spec.gradientTint ?? 0.8 },set:{
                spec.lastRGB = nil
                spec.gradientTint = $0
            }),in:0...1,step:0.01).accessibilityLabel("渐变明暗")
        } else {
            ColorPicker("终止色",selection:color($spec.lastRGB,fallback:0x2ecc99),supportsOpacity:false)
            Button("交换起止色") {
                let start = spec.firstRGB ?? 0x19387a
                spec.firstRGB = spec.lastRGB ?? 0x2ecc99
                spec.lastRGB = start
                spec.colorIndex = nil
            }
        }
        Text("渐变为近似预览。支持部分文本 DXF 写回。R2000 DWG 仅保留在本机工作副本。")
            .font(.caption).foregroundStyle(.secondary)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("关联边界 · \(path.layer) · #\(path.id)") {
                    if let region, !region.generated.isEmpty {
                        let count = region.generated.filter { $0.id == path.id || spec.holes.contains($0.id) }.count
                        Text("将新增 \(count) 条闭合多段线。填充跟随新边界，原始线段保留且不会联动。可一次撤销。").font(.caption)
                    } else if automatic {
                        Text("从可见圆与闭合多段线取区 · 标高 \(path.z) · 已选 \(spec.holes.count) 个内环。请核对预览后保存。")
                            .font(.caption)
                    }
                    Picker("样式",selection:$spec.style) {
                        ForEach(HatchStyle.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    ColorPicker(spec.style == .gradient ? "起始色" : "填充色",
                                selection:color($spec.firstRGB,fallback:spec.style == .gradient ? 0x19387a : 0x39b7a6,primary:true),
                                supportsOpacity:false)
                    if let layerRGB, spec.style != .gradient {
                        NavigationLink {
                            HatchPalette(spec:$spec,layerRGB:layerRGB)
                        } label: {
                            LabeledContent("ACI 索引色",value:spec.colorIndex.map { $0 == 256 ? "随图层" : "ACI \($0)" } ?? "自定义")
                        }
                        if dwg && spec.colorIndex == nil {
                            Text("自定义色仅保存在本机。要导出 DWG，请选择索引色或随图层。").font(.caption)
                        }
                    }
                    if spec.style == .gradient {
                        gradientControls
                    }
                    if spec.style != .solid { field("角度 (°)",$spec.angle) }
                    if spec.style == .lines || spec.style == .grid { field("间距",$spec.spacing) }
                    patternControls
                }
                if !spec.holes.isEmpty {
                    Section("孤岛检测") {
                        Picker("处理方式",selection:Binding(get:{ spec.mode },set:{ mode in
                            spec.islandMode = mode
                        })) {
                            ForEach(IslandMode.allCases,id:\.self) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented)
                        Text("交替按嵌套层数轮流填充。仅外层在第一层孔洞处停止。忽略孤岛填满外框。三种方式均保留所选边界。").font(.caption)
                    }
                }
                if !imported && !candidates.isEmpty {
                    Section("孔洞与孤岛 · 选择外框内的闭合路径") {
                        ForEach(candidates) { other in
                            Button {
                                if spec.holes.contains(other.id) { spec.holes.removeAll { $0 == other.id } }
                                else { spec.holes.append(other.id) }
                            } label: {
                                HStack {
                                    Text("\(other.layer) · #\(other.id)")
                                    Spacer()
                                    if let c = circles[other.id] {
                                        Text(String(format:"圆 (%.4g, %.4g) R%.4g",c.center.x,c.center.y,c.radius)).font(.caption)
                                    } else if let p = other.vertices.first?.point {
                                        Text(String(format:"(%.4g, %.4g)",p.x,p.y)).font(.caption)
                                    }
                                    Image(systemName:spec.holes.contains(other.id) ? "checkmark.circle.fill" : "circle")
                                }
                            }
                        }
                    }
                }
                Section("预览") {
                    Button("更新预览") { refresh() }
                    if let scene = preview, let h = scene.hatches.first {
                        Viewport(drawing:scene,hidden:[],camera:Camera()).frame(height:175)
                        Text(String(format:"近似净面积 %.7g 平方单位",h.area))
                    }
                    if let error { Text(error).foregroundStyle(.orange) }
                    if existing {
                        Button(imported ? "恢复原图填充" : "移除填充",role:.destructive) {
                            commit(HatchChange(boundary:path.id,spec:nil))
                            dismiss()
                        }
                    }
                }
                Text("部分文本 DXF 支持导出关联填充。部分 R2000 DWG 支持为闭合多段线与圆新增关联填充，以及修改已有样式、索引色和关联整圆。每条新边界只能关联一处填充。无法核对时，修改仅保存在本地。").font(.footnote)
            }
            .navigationTitle("边界填充").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("保存") {
                        commit(region?.change(spec) ?? HatchChange(boundary:path.id,spec:spec))
                        dismiss()
                    }
                        .disabled(preview == nil)
                }
            }
            .onAppear { refresh() }
            .onChange(of:spec) { _ in preview = nil; error = nil }
        }
    }
}
