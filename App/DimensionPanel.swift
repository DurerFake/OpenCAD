import SwiftUI

struct DimensionPanel: View {
    let line: Segment
    let existing: DimensionStyle?
    let commit: (DimensionChange) -> Void
    @State private var style: DimensionStyle
    @Environment(\.dismiss) private var dismiss

    init(line: Segment,existing: DimensionStyle?,commit: @escaping (DimensionChange) -> Void) {
        self.line = line
        self.existing = existing
        self.commit = commit
        let length = hypot(line.b.x-line.a.x,line.b.y-line.a.y)
        _style = State(initialValue:existing ?? DimensionStyle(offset:length*0.15,height:length*0.04))
    }

    private func field(_ title: String,_ number: Binding<Double>) -> some View {
        HStack {
            Text(title)
            TextField(title,value:number,format:.number.precision(.fractionLength(0...10)))
                .keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
        }
    }

    private func preview() throws -> Drawing {
        let result = try style.geometry(line)
        let d = Drawing()
        d.lines = [line] + result.edges
        d.labels = [result.label]
        d.fit()
        return d
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("图层 \(line.layer) · 直线 #\(line.id)") {
                    Picker("标注方向",selection:$style.axis) {
                        ForEach(DimensionAxis.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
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
                Text("尺寸取自源直线，随编辑自动更新。每条直线可保留一处本地尺寸，暂不支持导出。").font(.footnote)
            }
            .navigationTitle("直线尺寸标注").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
        }
    }

    private func save(_ value: DimensionStyle?) {
        commit(DimensionChange(line:line.id,style:value))
        dismiss()
    }
}
