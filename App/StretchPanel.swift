import SwiftUI

struct StretchPanel: View {
    private enum Mode: String, CaseIterable {
        case box = "框选", vector = "位移", pan = "平移", text = "命令行"
    }
    let drawing: Drawing
    let hidden: Set<String>
    @State var camera: Camera
    let commit: (Edit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.box
    @State private var window: StretchWindow?
    @State private var dx = ""
    @State private var dy = "0"
    @State private var input = ""
    @State private var preview: StretchPreview?
    @State private var busy = false
    @State private var error: String?
    @GestureState private var drag: DragGesture.Value? = nil
    @GestureState private var zoom: CGFloat = 1
    @FocusState private var typing: Bool

    private var command: String {
        if mode == .text { return input }
        guard let w = window else { return "" }
        return "STRETCH \(w.low.x),\(w.low.y) \(w.high.x),\(w.high.y) @\(dx),\(dy)"
    }

    private func adjusted(_ delta: CGSize,_ scale: CGFloat) -> Camera {
        var c = camera
        c.zoom = min(2000,max(0.02,camera.zoom*Double(scale)))
        let ratio = CGFloat(c.zoom/camera.zoom)
        c.offset.width = c.offset.width*ratio+delta.width
        c.offset.height = c.offset.height*ratio+delta.height
        return c
    }

    private func finish(_ event: DragGesture.Value,_ size: CGSize) {
        let a = camera.model(event.startLocation,in:drawing,size:size)
        let b = camera.model(event.location,in:drawing,size:size)
        error = nil
        switch mode {
        case .box:
            do {
                window = try StretchWindow(a,b)
                mode = .vector
            } catch { self.error = error.localizedDescription }
        case .vector:
            dx = String(b.x-a.x)
            dy = String(b.y-a.y)
        case .pan: camera = adjusted(event.translation,1)
        case .text: break
        }
    }

    private func overlay(_ view: Camera) -> some View {
        Canvas { context,size in
            func screen(_ p: SIMD2<Double>) -> CGPoint {
                view.screen(.init(p.x,p.y,0),in:drawing,size:size)
            }
            func draw(_ a: CGPoint,_ b: CGPoint,_ color: Color) {
                let rect = CGRect(x:a.x,y:a.y,width:b.x-a.x,height:b.y-a.y).standardized
                context.fill(Path(rect),with:.color(color.opacity(0.13)))
                context.stroke(Path(rect),with:.color(color),style:StrokeStyle(lineWidth:2,dash:[6,3]))
            }
            if mode == .box, let drag {
                draw(drag.startLocation,drag.location,.orange)
            } else if let w = window {
                draw(screen(w.low),screen(w.high),.orange)
                if mode == .vector, let drag {
                    var path = Path()
                    path.move(to:drag.startLocation)
                    path.addLine(to:drag.location)
                    context.stroke(path,with:.color(.mint),lineWidth:3)
                } else if let x = Double(dx), let y = Double(dy), x.isFinite, y.isFinite {
                    let v = SIMD2(x,y)
                    let a = screen(w.low+v), b = screen(w.high+v)
                    if a.x.isFinite && a.y.isFinite && b.x.isFinite && b.y.isFinite {
                        draw(a,b,.mint)
                    }
                }
            }
        }.allowsHitTesting(false)
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let view = mode == .pan ? adjusted(drag?.translation ?? .zero,zoom) : camera
            Viewport(drawing:drawing,hidden:hidden,camera:view)
                .overlay { overlay(view) }
                .contentShape(Rectangle())
                .gesture(DragGesture().updating($drag) { value,state,_ in state = value }
                    .onEnded { finish($0,proxy.size) })
                .simultaneousGesture(MagnificationGesture().updating($zoom) { value,state,_ in state = value }
                    .onEnded { if mode == .pan { camera = adjusted(.zero,$0) } })
                .onAppear {
                    if camera.pitch != 0 || camera.yaw != 0 {
                        camera = Camera().fitted(drawing,hidden:hidden,size:proxy.size)
                    }
                }
        }
    }

    private func check() {
        typing = false
        busy = true
        error = nil
        let request = command
        Task { @MainActor in
            defer { busy = false }
            do {
                preview = try await Library.shared.stretchPreview(request,drawing:drawing,hidden:hidden)
            } catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder private var editor: some View {
        Picker("模式",selection:$mode) {
            ForEach(Mode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).padding(.horizontal)
            .onChange(of:mode) { next in
                error = nil
                typing = false
                if next == .text && input.isEmpty, let w = window {
                    input = "STRETCH \(w.low.x),\(w.low.y) \(w.high.x),\(w.high.y) @\(dx),\(dy)"
                }
            }
        if mode == .text {
            Form {
                Section("选框两角和相对位移") {
                    TextField("STRETCH 8,-1 12,11 @5,0",text:$input,axis:.vertical)
                        .focused($typing).autocorrectionDisabled().textInputAutocapitalization(.characters)
                    Text("例  STRETCH 8,-1 12,11 @5,0").font(.caption.monospaced())
                    Text("移动框内端点、顶点、样条控制点、圆心与图块插入点。只处理可见、同高的受支持对象。")
                }
            }
        } else {
            Text(mode == .pan ? "拖动平移，双指缩放" : mode == .box ?
                 "拖框选择可见对象的端点、顶点、控制点、圆心或图块插入点" :
                 "拖出位移向量，或在下方输入精确数值")
                .font(.caption).padding(.horizontal)
            canvas
            HStack {
                Text("ΔX")
                TextField("横向",text:$dx).focused($typing)
                Text("ΔY")
                TextField("纵向",text:$dy).focused($typing)
            }.textFieldStyle(.roundedBorder).keyboardType(.numbersAndPunctuation).padding(.horizontal)
        }
        if let error { Text(error).font(.caption).foregroundStyle(.orange).padding(.horizontal) }
        if busy { ProgressView("检查图元与关联…") }
        else {
            Button("检查并预览") { check() }.buttonStyle(.borderedProminent)
                .disabled(mode != .text && window == nil)
        }
    }

    var body: some View {
        NavigationStack {
            VStack {
                if let preview {
                    Text("已选 \(preview.count) 个对象 · 橙色为原位置，绿色为结果").font(.subheadline)
                    PatternPreview(group:preview.before,copies:preview.after).background(Color.black)
                    Text(command).font(.caption.monospaced()).textSelection(.enabled)
                    Text("圆弧保持扫角，圆和图块整体移动。仅显示所选图元的线框。")
                        .font(.caption).padding(.horizontal)
                    HStack {
                        Button("调整选框和位移") { self.preview = nil }
                        Button("确认拉伸") { commit(preview.edit); dismiss() }.buttonStyle(.borderedProminent)
                    }
                } else { editor }
            }.padding(.bottom,8).disabled(busy)
            .navigationTitle("框选拉伸").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}
