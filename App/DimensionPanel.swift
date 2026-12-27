import SwiftUI

struct DimensionPanel: View {
    let line: Segment
    let curve: CurveEdit?
    let existing: [Int:DimensionStyle]
    let newSlot: Int
    let initial: DimensionStyle
    @State private var selection: Int
    @State private var command = ""
    @State private var commandError: String?
    let commit: (DimensionChange) -> Void
    @State private var style: DimensionStyle
    @Environment(\.dismiss) private var dismiss

    init(line: Segment,curve: CurveEdit?,existing: [Int:DimensionStyle],commit: @escaping (DimensionChange) -> Void) {
        self.line = line
        self.curve = curve
        self.existing = existing
        self.commit = commit
        let length = curve.map { $0.radius*2 } ?? hypot(line.b.x-line.a.x,line.b.y-line.a.y)
        var initial = DimensionStyle(offset:length*0.15,height:length*0.04)
        if let curve {
            initial.axis = .radius
            let delta = (line.a+line.b)*0.5-curve.center
            let angle = atan2(delta.y,delta.x)
            let start = curve.angles?.x ?? 0
            let sweep = curve.angles.map { CADArc.normalized($0.y-$0.x) } ?? (2 * Double.pi)
            initial.position = min(1,CADArc.normalized(angle-start)/sweep)
        }
        let slot = (0...existing.count).first { existing[$0] == nil } ?? existing.count
        newSlot = slot
        let selected = existing.keys.min() ?? slot
        let used = Set(existing.values.map { $0.axis })
        if let unused = DimensionAxis.choices(for:line.kind).first(where:{ axis in
            if axis == .horizontal && line.a.x == line.b.x { return false }
            if axis == .vertical && line.a.y == line.b.y { return false }
            return !used.contains(axis)
        }) {
            initial.axis = unused
        }
        if let farthest = existing.values.map({ abs($0.offset) }).max() {
            initial.offset = farthest + initial.height*3
        }
        self.initial = initial
        _selection = State(initialValue:selected)
        _style = State(initialValue:existing[selected] ?? initial)
    }

    private func field(_ title: String,_ number: Binding<Double>) -> some View {
        HStack {
            Text(title)
            TextField(title,value:number,format:.number.precision(.fractionLength(0...10)))
                .keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
        }
    }

    private func preview() throws -> Drawing {
        let result = try style.geometry(line,curve:curve)
        let d = Drawing()
        if let curve {
            let points = try curve.geometry().points
            d.lines = zip(points,points.dropFirst()).map { a,b in
                Segment(id:line.id,layer:line.layer,kind:line.kind,a:a,b:b)
            }
        } else { d.lines = [line] }
        d.lines += result.edges
        d.labels = [result.label]
        for (slot,other) in existing.sorted(by:{ $0.key < $1.key }) where slot != selection {
            let sibling = try other.geometry(line,curve:curve)
            d.lines += sibling.edges
            d.labels.append(sibling.label)
        }
        d.fit()
        return d
    }

    private var dimensionPicker: some View {
        Picker("当前标注",selection:$selection) {
            ForEach(existing.keys.sorted(),id:\.self) { slot in
                if let value = existing[slot] {
                    Text("#\(slot) · \(value.axis.rawValue) · 偏移 \(value.offset.formatted())").tag(slot)
                }
            }
            Text("新增标注").tag(newSlot)
        }
        .onChange(of:selection) { slot in
            style = existing[slot] ?? initial
            command = ""
            commandError = nil
        }
    }

    private func applyCommand() {
        do {
            let next = try style.applying(command,kind:line.kind)
            _ = try next.geometry(line,curve:curve)
            style = next
            commandError = nil
        } catch { commandError = error.localizedDescription }
    }

    private var ordinateFields: some View {
        let options = OrdinateFeature.choices(line.kind)
        let selected = Binding<OrdinateFeature>(get:{ style.feature ?? options.first ?? .start },
                                               set:{ style.feature = $0 })
        let x = Binding<Double>(get:{ style.datum?.x ?? 0 },set:{ style.datum = .init($0,style.datum?.y ?? 0) })
        let y = Binding<Double>(get:{ style.datum?.y ?? 0 },set:{ style.datum = .init(style.datum?.x ?? 0,$0) })
        return Group {
            Picker("测量点",selection:selected) {
                ForEach(options,id:\.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            field("基准 X",x)
            field("基准 Y",y)
            Button("使用世界坐标原点") { style.datum = .zero }
            Text("读数为测量点坐标减去基准坐标。基准点固定，引线随测量点移动。").font(.caption)
        }
    }

    private var commandEntry: some View {
        DisclosureGroup("命令行") {
            TextField(style.axis.command + " 10 2 1",text:$command)
                .autocorrectionDisabled().textInputAutocapitalization(.characters)
                .onSubmit { applyCommand() }
            Text(DimensionAxis.choices(for:line.kind).map { $0.command }.joined(separator:" · "))
                .font(.caption.monospaced())
            Text("命令后输入偏移，可追加字高、小数位数。应用后请核对预览并保存。").font(.caption)
            Text("坐标标注可在轴名后追加测量点和基准。例如 DIMORDINATE X \(OrdinateFeature.choices(line.kind).first?.rawValue ?? "START") @0,0 10 2 1").font(.caption)
            Button("应用到预览") { applyCommand() }
            if let commandError { Text(commandError).foregroundStyle(.orange) }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("图层 \(line.layer) · \(line.kind) #\(line.id)") {
                    if !existing.isEmpty { dimensionPicker }
                    commandEntry
                    Picker("标注类型",selection:$style.axis) {
                        ForEach(DimensionAxis.choices(for:line.kind),id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.menu)
                    if style.axis.isOrdinate { ordinateFields }
                    if style.axis == .radius || style.axis == .diameter {
                        let position = Binding<Double>(get:{ style.position ?? 0.5 },set:{ style.position = $0 })
                        Text("引线位置 · \(Int((position.wrappedValue*100).rounded()))%")
                        Slider(value:position,in:0...1).accessibilityLabel("引线位置")
                    }
                    field(style.axis.isOrdinate ? "引线长度（可为负）" : "偏移距离",$style.offset)
                    Button("翻到另一侧") { style.offset = -style.offset }
                    field("字高",$style.height)
                    Stepper("小数位数 \(style.precision)",value:$style.precision,in:0...8)
                    TextField("前缀",text:$style.prefix)
                    TextField("后缀（不换算单位）",text:$style.suffix)
                }
                Section("预览") {
                    switch Result(catching:preview) {
                    case .success(let d):
                        Viewport(drawing:d,hidden:[],camera:Camera())
                            .overlay { TextOverlay(drawing:d,camera:Camera(),hidden:[],query:"") }
                            .frame(height:170)
                        Text(d.labels.first?.text ?? "").font(.body.monospacedDigit())
                        Button("保存标注") { save(style) }
                    case .failure(let error):
                        Text(error.localizedDescription).foregroundStyle(.orange)
                    }
                    if existing[selection] != nil {
                        Button("删除当前标注",role:.destructive) { save(nil) }
                    }
                }
                Text("预览包含此对象的全部尺寸。保存后可再次点选源对象新增标注。本地尺寸随源对象更新。部分文本 DXF 可另存带非关联尺寸的副本。").font(.footnote)
            }
            .navigationTitle("尺寸标注").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
        }
    }

    private func save(_ value: DimensionStyle?) {
        commit(DimensionChange(line:line.id,style:value,slot:selection))
        dismiss()
    }
}
