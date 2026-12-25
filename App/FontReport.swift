import SwiftUI
import UniformTypeIdentifiers

struct FontReport: View {
    let item: Project
    @Binding var drawing: Drawing
    @State private var target: UInt64?
    @State private var importing = false
    @State private var busy = false
    @State private var error: String?

    private func change(_ id: UInt64,_ url: URL?) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { drawing = try await Library.shared.setFont(item,style:id,url:url) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func usage(_ row: FontUsage) -> some View {
        let style = row.style
        let installed = drawing.strokeFonts[row.id] != nil
        return Section {
            LabeledContent("主字体",value:style.file.isEmpty ? "未指定" : DrawingFont.filename(style.file))
            if !style.big.isEmpty {
                LabeledContent("大字体",value:DrawingFont.filename(style.big))
                Text("暂不解析 Bigfont 大字体。缺字时整行改用系统字体。").font(.footnote)
            }
            LabeledContent("使用 SHX 的对象",value:"\(row.drawn) / \(row.total)")
            LabeledContent("仅使用系统字体",value:"\(row.total-row.drawn)")
            if drawing.invalidFonts.contains(row.id) {
                Text("本地字体副本不可用，请重新导入。").foregroundStyle(.orange)
            }
            if row.multiline > 0 {
                Text("多行文字共 \(row.multiline) 个对象，SHX 绘制 \(row.strokeRows) 行，系统字体绘制 \(row.systemRows) 行。").font(.footnote)
                if row.mixed > 0 { Text("其中 \(row.mixed) 个对象有部分段落使用系统字体。").font(.footnote) }
                if row.formatted > 0 { Text("含格式的 \(row.formatted) 个对象使用系统字体近似排版。").font(.footnote) }
            }
            if row.limited > 0 { Text("超过绘制容量的 \(row.limited) 条文字使用系统字体。").font(.footnote) }
            if let example = row.example {
                Text("缺字或不支持的笔画示例").font(.caption)
                Text(example).textSelection(.enabled)
            }
            if style.vertical {
                Text("竖排样式暂按横排预览。")
            } else {
                Button(installed ? "替换本项目的 SHX" : "从文件选择 SHX") {
                    target = row.id
                    importing = true
                }
                if style.file.lowercased() == "openstroke.shx",
                   let demo = Bundle.main.url(forResource:"OpenStroke",withExtension:"shx") {
                    Button("使用内置 OpenStroke 示例字体") { change(row.id,demo) }
                }
            }
            if installed || drawing.invalidFonts.contains(row.id) {
                Button("恢复系统字体",role:.destructive) { change(row.id,nil) }
            }
        } header: {
            Text((style.name.isEmpty ? "未命名样式" : style.name)+" · #"+String(row.id,radix:16,uppercase:true))
        }
    }

    var body: some View {
        List {
            Text("为当前项目的文字样式指定本地 SHX。支持横排单行文字、纯文本多行文字与图块属性。多行文字缺字时按段落替代。每份字体最多 8 MB，仅供本机预览，导出时保留原图字体引用。")
                .font(.footnote)
            if drawing.fontReport.isEmpty { Text("未找到可识别的文字样式。") }
            ForEach(drawing.fontReport) { row in usage(row) }
        }
        .navigationTitle("字体与替代显示")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .overlay { if busy { ProgressView("正在加载字体").padding().background(.regularMaterial) } }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.data]) { result in
            guard let target else { return }
            do { change(target,try result.get()) }
            catch { self.error = error.localizedDescription }
        }
        .alert("字体提示",isPresented:Binding(get:{ error != nil },set:{ if !$0 { error = nil } })) {
            Button("好",role:.cancel) {}
        } message: { Text(error ?? "") }
    }
}
