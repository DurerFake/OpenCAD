import SwiftUI

struct DrawPanel: View {
    let layers: [String]
    let commit: (Edit,String) -> Void
    @State private var kind = ShapeKind.line
    @State private var layer = "0"
    @State private var start = ""
    @State private var end = ""
    @State private var command = ""
    @State private var manual = false
    @Environment(\.dismiss) private var close
    private var text: String { manual ? command : "\(kind.rawValue) \(start) \(end)" }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("方式",selection:$manual) {
                        Text("绘图面板").tag(false)
                        Text("命令行").tag(true)
                    }.pickerStyle(.segmented)
                    Picker("图层",selection:$layer) {
                        ForEach(Set(layers + ["0"]).sorted(),id:\.self) { Text($0).tag($0) }
                    }
                }
                Section {
                    if manual {
                        TextField("LINE 0,0 @120,0",text:$command)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    } else {
                        Picker("图形",selection:$kind) {
                            ForEach(ShapeKind.allCases,id:\.self) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented)
                        Button("绘制多段线") {
                            command = "PLINE 0,0 100,0 100,50 C"
                            manual = true
                        }
                        TextField(kind == .circle ? "圆心 x,y" : "起点 x,y",text:$start).keyboardType(.numbersAndPunctuation)
                        TextField(kind == .circle ? "半径" : "终点 x,y 或 @dx,dy",text:$end).keyboardType(.numbersAndPunctuation)
                    }
                } footer: {
                    Text("LINE 0,0 @120,0\nRECTANG 10,10 80,60\nCIRCLE 30,40 12\nPLINE 0,0 50,0,1 @0,50 C\n第三个数为出段凸度，末尾 C 表示闭合。").font(.caption.monospaced())
                }
                if let primitive = try? Primitive(text,layer:layer) {
                    Section("预览") {
                        Canvas { context,size in
                            let lines = primitive.segments(id:1)
                            let d = Drawing()
                            d.lines = lines
                            d.fit()
                            let view = Camera()
                            var path = Path()
                            for line in lines {
                                path.move(to:view.screen(line.a,in:d,size:size))
                                path.addLine(to:view.screen(line.b,in:d,size:size))
                            }
                            context.stroke(path,with:.color(.mint),lineWidth:2)
                        }.frame(height:130)
                        Button("添加到本地工作副本") { close(); commit(Edit(create:primitive),layer) }
                    }
                } else if manual, let poly = try? Polyline.parse(text,layer:layer) {
                    Section("多段线预览") {
                        PolyCanvas(shape:poly,index:.constant(0))
                        Button("添加到本地工作副本") {
                            close()
                            commit(Edit(poly:PolyChange(remove:[],add:[poly])),layer)
                        }
                    }
                }
            }.navigationTitle("二维绘图").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("取消") { close() } }
        }
    }
}
