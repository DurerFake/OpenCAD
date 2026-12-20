import SwiftUI

struct DimensionPanel: View {
    let line: Segment
    let curve: CurveEdit?
    let existing: DimensionStyle?
    let commit: (DimensionChange) -> Void
    @State private var style: DimensionStyle
    @Environment(\.dismiss) private var dismiss

    init(line: Segment,curve: CurveEdit?,existing: DimensionStyle?,commit: @escaping (DimensionChange) -> Void) {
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
        _style = State(initialValue:existing ?? initial)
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
        d.fit()
        return d
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("图层 \(line.layer) · \(line.kind) #\(line.id)") {
                    Picker("标注类型",selection:$style.axis) {
                        ForEach(DimensionAxis.choices(for:line.kind),id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    if style.axis == .radius || style.axis == .diameter {
                        let position = Binding<Double>(get:{ style.position ?? 0.5 },set:{ style.position = $0 })
                        Text("引线位置 · \(Int((position.wrappedValue*100).rounded()))%")
                        Slider(value:position,in:0...1).accessibilityLabel("引线位置")
                    }
                    field("偏移距离",$style.offset)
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
                    if existing != nil {
                        Button("删除本地标注",role:.destructive) { save(nil) }
                    }
                }
                Text("尺寸随源对象自动更新。每个对象可保留一处本地尺寸，暂不支持导出。").font(.footnote)
            }
            .navigationTitle("尺寸标注").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
        }
    }

    private func save(_ value: DimensionStyle?) {
        commit(DimensionChange(line:line.id,style:value))
        dismiss()
    }
}
