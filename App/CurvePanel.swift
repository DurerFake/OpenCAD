import SwiftUI

struct CurvePanel: View {
    let source: CurveEdit
    let commit: (CurveEdit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var x = ""
    @State private var y = ""
    @State private var radius = ""
    @State private var start = ""
    @State private var end = ""

    @State private var length = LengthInput()
    @State private var adjusting = false

    private var change: CurveEdit? {
        if adjusting { return try? LengthChange(length.command).revised(source) }
        guard let a = Double(x), let b = Double(y), let r = Double(radius) else { return nil }
        var edit = source
        edit.center.x = a
        edit.center.y = b
        edit.radius = r
        if let angles = source.angles {
            guard let s = Double(start), let t = Double(end) else { return nil }
            func radians(_ degrees: Double,_ original: Double) -> Double {
                if degrees == original*180 / .pi { return original }
                return CADArc.normalized(degrees.truncatingRemainder(dividingBy:360) * .pi/180)
            }
            edit.angles = .init(radians(s,angles.x),radians(t,angles.y))
        }
        return edit
    }

    private func field(_ label: String,_ input: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(label,text:input).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
        }
    }

    @ViewBuilder private var parameters: some View {
        Section("圆心和半径") {
            field("X",$x)
            field("Y",$y)
            field("半径",$radius)
        }
        if source.angles != nil {
            Section("逆时针角度") {
                field("起始角（度）",$start)
                field("终止角（度）",$end)
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let arc = try? source.geometry().arc {
                    Picker("修改方式",selection:$adjusting) {
                        Text("圆心与角度").tag(false)
                        Text("调整弧长").tag(true)
                    }.pickerStyle(.segmented)
                    if adjusting {
                        Section("沿原圆弧调整") {
                            LengthControls(input:$length,current:arc.sweep*arc.radius,arc:true)
                        }
                    }
                }
                if !adjusting { parameters }
                if let change, let result = try? change.geometry() {
                    Section {
                        Canvas { context,size in
                            let scale = 0.43 * Double(min(size.width,size.height)) / change.radius
                            var path = Path()
                            for (i,p) in result.points.enumerated() {
                                let offset = (p-change.center)*Double(scale)
                                let q = CGPoint(x:size.width/2+CGFloat(offset.x),y:size.height/2-CGFloat(offset.y))
                                if i == 0 { path.move(to:q) } else { path.addLine(to:q) }
                            }
                            context.stroke(path,with:.color(.mint),lineWidth:2)
                        }.frame(height:130)
                        if let arc = result.arc {
                            LabeledContent("圆心角",value:String(format:"%.9g°",arc.sweep*180 / Double.pi))
                            LabeledContent("弧长",value:String(format:"%.9g",arc.sweep*arc.radius))
                        }
                        Button("保存到工作副本") { dismiss(); commit(change) }.disabled(change == source)
                    } header: { Text("预览") } footer: {
                        Text("仅修改此对象。导出时会复核参数，DWG 仅支持部分 R2000 记录。")
                    }
                } else { Text(adjusting ? "请输入有效参数，结果圆心角须在 0° 和 360° 之间。" : "请检查坐标、正半径和起止角。").foregroundStyle(.red) }
            }.navigationTitle(source.angles == nil ? "编辑圆" : "编辑圆弧")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
            .onAppear {
                x = String(source.center.x)
                y = String(source.center.y)
                radius = String(source.radius)
                if let angles = source.angles {
                    start = String(angles.x*180 / .pi)
                    end = String(angles.y*180 / .pi)
                }
            }
        }
    }
}
