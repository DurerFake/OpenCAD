import SwiftUI

struct PaperPanel: View {
    let item: Project
    let model: Drawing
    let hidden: Set<String>
    @State var layout: PaperLayout
    @State private var page: Drawing?
    @State private var error: String?
    @State private var camera = Camera()
    @GestureState private var drag = CGSize.zero
    @GestureState private var magnification: CGFloat = 1
    @Environment(\.dismiss) private var dismiss

    private func adjusted(_ delta: CGSize,_ scale: CGFloat) -> Camera {
        var view = camera
        view.zoom = min(2000,max(0.02,camera.zoom*Double(scale)))
        let ratio = CGFloat(view.zoom/camera.zoom)
        view.offset.width = camera.offset.width*ratio+delta.width
        view.offset.height = camera.offset.height*ratio+delta.height
        return view
    }

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Button("返回模型") { dismiss() }
                Spacer()
                if let page, !page.faces.isEmpty {
                    Button { camera.wireframe.toggle() } label: {
                        Image(systemName:camera.wireframe ? "cube" : "cube.fill")
                    }.accessibilityLabel(camera.wireframe ? "切换到着色" : "切换到线框")
                }
                Menu {
                    ForEach(model.layouts) { tab in
                        Button(tab.name) { layout = tab }
                    }
                } label: {
                    Label(layout.name,systemImage:"chevron.down").lineLimit(1)
                }
            }.padding()
            if let page, page.layoutID == layout.id {
                GeometryReader { proxy in
                    let view = adjusted(drag,magnification)
                    Viewport(drawing:page,hidden:hidden,camera:view)
                        .overlay { TextOverlay(drawing:page,camera:view,hidden:hidden,query:"") }
                        .contentShape(Rectangle())
                        .gesture(DragGesture().updating($drag) { v,state,_ in state = v.translation }
                            .onEnded { camera = adjusted($0.translation,1) })
                        .simultaneousGesture(MagnificationGesture().updating($magnification) { v,state,_ in state = v }
                            .onEnded { camera = adjusted(.zero,$0) })
                        .onAppear { camera = Camera(wireframe:camera.wireframe).fitted(page,hidden:hidden,size:proxy.size) }
                        .onChange(of:proxy.size) { camera = Camera(wireframe:camera.wireframe).fitted(page,hidden:hidden,size:$0) }
                        .overlay(alignment:.bottomTrailing) {
                            Button("全图") { camera = Camera(wireframe:camera.wireframe).fitted(page,hidden:hidden,size:proxy.size) }
                                .buttonStyle(.borderedProminent).padding()
                        }
                        .overlay {
                            if page.lines.isEmpty && page.labels.isEmpty && page.faces.isEmpty && page.ribbons.isEmpty && page.hatches.isEmpty {
                                Text("此布局没有可预览内容").padding().background(.regularMaterial)
                            }
                        }
                }.id(layout.id)
                if !page.fontReport.isEmpty {
                    Menu("布局字体与替代显示") {
                        ForEach(page.fontReport) { row in
                            Text("\(row.style.name) · 含 SHX \(row.drawn) 个 · 仅系统字体 \(row.total-row.drawn) 个")
                        }
                    }
                }
                if !page.omissions.isEmpty || page.warning != 0 {
                    Menu {
                        if page.warning != 0 { Text("读取警告 \(page.warning)") }
                        ForEach(page.omissions.keys.sorted(),id:\.self) { key in
                            Text("\(key) × \(page.omissions[key] ?? 0)")
                        }
                    } label: { Label("布局预览不完整 · 查看报告",systemImage:"exclamationmark.triangle") }
                    .padding(.top,8)
                }
            } else if let error {
                Spacer()
                Text(error).padding()
                Spacer()
            } else {
                Spacer()
                ProgressView("正在读取布局")
                Spacer()
            }
            Text("只读布局 · 正交视口支持面片、线宽与填充，俯视时显示文字")
                .font(.caption).foregroundStyle(.secondary).padding()
        }
        .task(id:layout.id) {
            page = nil
            error = nil
            do {
                let loaded = try await Library.shared.sheet(layout,item:item,model:model,hidden:hidden)
                try Task.checkCancellation()
                page = loaded
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
