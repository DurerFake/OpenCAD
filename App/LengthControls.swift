import SwiftUI

struct LengthInput {
    var start = false
    var mode = LengthChange.Mode.total
    var number = ""
    var typed = false
    var text = ""
    var command: String {
        typed ? text : "LENGTHEN \(start ? "START" : "END") \(mode.rawValue) \(number)"
    }
}

struct LengthControls: View {
    @Binding var input: LengthInput
    let current: Double
    var arc = false
    var allowCommand = true

    var body: some View {
        LabeledContent("原长",value:String(format:"%.9g",current))
        if allowCommand {
            Picker("输入方式",selection:$input.typed) {
                Text("参数").tag(false)
                Text("命令行").tag(true)
            }.pickerStyle(.segmented)
        }
        if input.typed {
            TextField("LENGTHEN END DELTA 5",text:$input.text)
                .autocorrectionDisabled().textInputAutocapitalization(.characters)
            Text("LENGTHEN  起点 START 或终点 END  \(arc ? "TOTAL / DELTA / PERCENT / ANGLE / DELTAANGLE" : "TOTAL / DELTA / PERCENT")  数值")
                .font(.caption.monospaced())
        } else {
            Picker("移动端点",selection:$input.start) {
                Text("起点").tag(true)
                Text("终点").tag(false)
            }.pickerStyle(.segmented)
            Picker("计算方式",selection:$input.mode) {
                ForEach(LengthChange.Mode.allCases.filter { arc || !$0.angular },id:\.self) {
                    Text($0.title).tag($0)
                }
            }
            TextField(input.mode.title,text:$input.number).keyboardType(.numbersAndPunctuation)
        }
        Text("另一端固定。增量可为负，百分比输入 150 表示原长的 1.5 倍。").font(.caption)
    }
}
