import SwiftUI

struct MovePanel: View {
    let selection: Segment
    let commit: (Move) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var dx = ""
    @State private var dy = "0"
    @State private var text = ""
    @State private var commandMode = false
    private var command: String { commandMode ? text : "MOVE @\(dx),\(dy)" }

    var body: some View {
        NavigationStack {
            Form {
                Section("直线 #\(selection.id) · \(selection.layer)") {
                    Picker("方式",selection:$commandMode) {
                        Text("精确移动").tag(false)
                        Text("命令行").tag(true)
                    }.pickerStyle(.segmented)
                    if commandMode {
                        TextField("MOVE @120,0",text:$text).autocorrectionDisabled().textInputAutocapitalization(.characters)
                    } else {
                        TextField("X 位移",text:$dx).keyboardType(.numbersAndPunctuation)
                        TextField("Y 位移",text:$dy).keyboardType(.numbersAndPunctuation)
                    }
                }
                if let move = try? Move(id:selection.id,command:command) {
                    Section("移动后坐标 · 图纸单位") {
                        ForEach([selection.a,selection.b],id:\.self) { p in
                            Text(String(format:"X %.6f   Y %.6f",p.x+move.x,p.y+move.y)).font(.subheadline.monospacedDigit())
                        }
                    }
                    Button("确认移动并保存到本机") { dismiss(); commit(move) }
                } else { Text("输入相对位移，例如向右移动 120 个单位，X 填 120，Y 填 0。") }
            }.navigationTitle("移动直线").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("取消") { dismiss() } }
        }
    }
}

extension Camera {
    func pickLine(_ point: CGPoint, in d: Drawing, size: CGSize, hidden: Set<String>) -> Segment? {
        var best: Segment?
        var distance: CGFloat = 18
        for line in d.lines where line.kind == "LINE" && !hidden.contains(line.layer) && line.a.z == line.b.z {
            let a = screen(line.a,in:d,size:size)
            let b = screen(line.b,in:d,size:size)
            let dx = b.x-a.x, dy = b.y-a.y
            let dot = (point.x-a.x)*dx + (point.y-a.y)*dy
            let t = min(1,max(0,dot/max(1e-10,dx*dx+dy*dy)))
            let delta = hypot(a.x+t*dx-point.x,a.y+t*dy-point.y)
            if delta < distance { best = line; distance = delta }
        }
        return best
    }
}
