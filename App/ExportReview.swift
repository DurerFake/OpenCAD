import SwiftUI
import UniformTypeIdentifiers

struct ExportReview: View {
    @Environment(\.dismiss) private var dismiss
    let item: Project
    let drawing: Drawing
    let markCount: Int
    let metrics: ViewerMetrics
    @State private var original = false
    @State private var snapshot = false
    @State private var snapshotArrays = false
    @State private var busy = false
    @State private var copy: CADCopy?
    @State private var problem: String?
    @State private var saving = false
    @State private var saveError: String?

    private var edited: Bool { !drawing.history.done.isEmpty }
    private var useOriginal: Bool { !edited || original }
    private var ext: String { item.copyExtension }
    private var needsConsent: Bool { !useOriginal && !drawing.dimensions.isEmpty && ext == "dxf" }
    private var needsArrayConsent: Bool { !useOriginal && !drawing.patterns.isEmpty }
    private var name: String {
        let stem = (item.name as NSString).deletingPathExtension
        if copy?.isOriginal == true { return stem + "-原图." + ext }
        return stem + (needsArrayConsent ? "-非关联阵列副本." : "-副本.") + ext
    }

    private func reset() {
        copy = nil
        problem = nil
        saveError = nil
    }

    private func prepare() {
        guard !busy else { return }
        reset()
        busy = true
        let begin = ViewerMetrics.now, source = useOriginal
        Task { @MainActor in
            defer { busy = false }
            do {
                if source { copy = try await Library.shared.originalCopy(item) }
                else {
                    copy = try await Library.shared.export(item,scene:drawing,target:ext,
                                                           snapshotDimensions:snapshot,snapshotArrays:snapshotArrays)
                }
                metrics.exported(from:begin,original:source,success:true)
            } catch {
                metrics.exported(from:begin,original:source,success:false)
                problem = error.localizedDescription
            }
        }
    }

    @ViewBuilder private var result: some View {
        if busy {
            ProgressView(useOriginal ? "读取原图…" : "生成副本并重新读取核对…")
        } else if let problem {
            Label("未生成副本",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
            Text(problem).textSelection(.enabled)
            if !useOriginal {
                Text("本机编辑仍保留。切换到“导入原图”可取回未修改的文件。")
            }
        } else if let copy {
            Label(copy.isOriginal ? "原图可保存" : "副本已通过重读检查",systemImage:"checkmark.circle")
                .foregroundStyle(.mint).accessibilityIdentifier("export.ready")
            Text(name).lineLimit(2)
            LabeledContent("文件大小",value:ByteCountFormatter.string(fromByteCount:Int64(copy.bytes.count),countStyle:.file))
            if copy.isOriginal {
                Text("文件与导入原图逐字节一致。此文件不包含本机编辑。")
            } else {
                Text("已核对可解析的图元、图层和布局列表。仍需在目标 CAD 中检查显示效果与对象关联。")
                if needsArrayConsent {
                    Text("副本中阵列成员可独立编辑。修改源对象不会更新其他成员。").foregroundStyle(.orange)
                }
                if ext == "dwg" { Text("DWG 缩略图及范围缓存可能未更新，打开后请使用全图。") }
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("文件内容") {
                    if edited {
                        Picker("文件内容",selection:$original) {
                            Text("当前工作副本").tag(false)
                            Text("导入原图").tag(true)
                        }.pickerStyle(.segmented).disabled(busy)
                            .onChange(of:original) { _ in reset(); snapshot = false; snapshotArrays = false }
                    }
                    Text(useOriginal ? "原样复制导入文件，不会撤销本机修改。" :
                         "检查并导出当前图纸。编辑历史仅保存在本机。")
                    if needsArrayConsent {
                        Toggle("允许在副本中解除阵列关联",isOn:$snapshotArrays)
                            .disabled(busy).onChange(of:snapshotArrays) { _ in reset() }
                            .accessibilityIdentifier("export.arrayConsent")
                        Text("将 \(drawing.patterns.count) 组阵列的 \(drawing.owners.count) 个副本按当前位置写成独立对象。副本不含阵列参数，本机仍可联动编辑。")
                        DisclosureGroup("核对阵列") {
                            ForEach(drawing.patterns.keys.sorted(),id:\.self) { id in
                                if let pattern = drawing.patterns[id] {
                                    let source = String(id,radix:16,uppercase:true)
                                    LabeledContent("\(pattern.mode.rawValue) #\(source)",
                                                   value:"源 \(pattern.members.count+1) · 副本 \(pattern.activeIndices.count) · 跳过 \(pattern.omitted?.count ?? 0)")
                                }
                            }
                        }
                    }
                    if needsConsent {
                        Toggle("允许导出非关联尺寸",isOn:$snapshot)
                            .disabled(busy).onChange(of:snapshot) { _ in reset() }
                        Text("尺寸保留当前读数，副本中的几何改变后不再自动更新。本机仍保留关联。")
                    }
                    if let saveError { Text(saveError).foregroundStyle(.orange) }
                    if let _ = copy {
                        Button("保存 \(ext.uppercased()) 文件…") { saving = true }
                            .accessibilityIdentifier("export.save")
                    } else if !busy {
                        Button(useOriginal ? "准备原图" : "检查工作副本") { prepare() }
                            .disabled((needsConsent && !snapshot) || (needsArrayConsent && !snapshotArrays)).accessibilityIdentifier("export.check")
                    }
                    result
                }
                Section("本机工作副本") {
                    LabeledContent("已应用的编辑",value:String(drawing.history.done.count))
                    LabeledContent("本机批注（不导出）",value:String(markCount))
                    if !drawing.patterns.isEmpty {
                        LabeledContent("本机关联阵列",value:String(drawing.patterns.count))
                    }
                    if drawing.warning != 0 { Text("解析警告码 \(drawing.warning)").foregroundStyle(.orange) }
                    if !drawing.omissions.isEmpty {
                        Text("未完整显示的对象").foregroundStyle(.orange)
                        ForEach(drawing.omissions.keys.sorted(),id:\.self) { key in
                            LabeledContent(key,value:String(drawing.omissions[key] ?? 0))
                        }
                    }
                }
                Section("格式与完整性") {
                    Text("保留 \(ext.uppercased()) 格式。跨格式转换可能丢失对象或改变图块引用，当前已禁用。")
                    if item.url.pathExtension.lowercased() == "dxfb" {
                        Text("原图为二进制 DXF，副本保留二进制编码。")
                    }
                }
            }
            .navigationTitle("导出检查").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) {
                Button("关闭") { dismiss() }.accessibilityIdentifier("export.close")
            } }
            .fileExporter(isPresented:$saving,document:copy,contentType:.data,defaultFilename:name) { outcome in
                switch outcome {
                case .success: dismiss()
                case .failure(let error): saveError = error.localizedDescription
                }
            }
        }
    }
}
