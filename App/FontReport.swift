import SwiftUI
import UniformTypeIdentifiers

struct FontReport: View {
    let item: Project
    @Binding var drawing: Drawing
    @State private var target: UInt64?
    @State private var importPage: Int?
    @State private var importing = false
    @State private var busy = false
    @State private var error: String?

    private func change(_ id: UInt64,_ url: URL?,page: Int? = nil) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { drawing = try await Library.shared.setFont(item,style:id,url:url,bigPage:page) }
            catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder
    private func bigControls(_ row: FontUsage) -> some View {
        let page = drawing.strokeFonts[row.id]?.big?.page
        let name = DrawingFont.filename(row.style.big)
        if !name.isEmpty { LabeledContent("图纸大字体",value:name) }
        if let page {
            LabeledContent("本地大字体",value:page == 41 ? "繁体中文 · Big5" : "简体中文 · GBK")
        }
        if drawing.invalidBigFonts.contains(row.id) {
            Text("本地大字体无法读取，请重新导入。").foregroundStyle(.orange)
        }
        if !row.style.vertical {
            Menu(page == nil ? "选择 Bigfont 大字体" : "替换 Bigfont 大字体") {
                Button("简体中文 · GBK") { target = row.id; importPage = 39; importing = true }
                Button("繁体中文 · Big5") { target = row.id; importPage = 41; importing = true }
            }
            if name.lowercased() == "openhan.shx",
               let url = Bundle.main.url(forResource:"OpenHan",withExtension:"shx") {
                Button("使用内置 OpenHan 示例大字体") { change(row.id,url,page:39) }
            }
        }
        if page != nil || drawing.invalidBigFonts.contains(row.id) {
            Button("移除项目大字体",role:.destructive) { change(row.id,nil,page:page ?? 39) }
        }
    }

    private func usage(_ row: FontUsage) -> some View {
        let style = row.style
        let installed = (drawing.strokeFonts[row.id]?.mainSize ?? 0) > 0
        return Section {
            LabeledContent("主字体",value:style.file.isEmpty ? "未指定" : DrawingFont.filename(style.file))
            bigControls(row)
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
                    importPage = nil
                    importing = true
                }
                if style.file.lowercased() == "openstroke.shx",
                   let demo = Bundle.main.url(forResource:"OpenStroke",withExtension:"shx") {
                    Button("使用内置 OpenStroke 示例字体") { change(row.id,demo) }
                }
            }
            if installed || drawing.invalidFonts.contains(row.id) {
                Button("移除项目主字体",role:.destructive) { change(row.id,nil) }
            }
        } header: {
            Text((style.name.isEmpty ? "未命名样式" : style.name)+" · #"+String(row.id,radix:16,uppercase:true))
        }
    }

    var body: some View {
        List {
            Text("为当前项目的文字样式指定本地 SHX。支持横排单行文字、纯文本多行文字与图块属性。中英文混排可分别指定主字体与大字体，缺字时单行整行、多行按段落替代。每份字体最多 8 MB，仅供本机预览，导出时保留原图字体引用。")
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
            do { change(target,try result.get(),page:importPage) }
            catch { self.error = error.localizedDescription }
        }
        .alert("字体提示",isPresented:Binding(get:{ error != nil },set:{ if !$0 { error = nil } })) {
            Button("好",role:.cancel) {}
        } message: { Text(error ?? "") }
    }
}
