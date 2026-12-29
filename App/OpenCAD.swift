import SwiftUI
import UniformTypeIdentifiers

@main
struct OpenCAD: App {
    var body: some Scene { WindowGroup { Home() } }
}

struct Home: View {
    @State private var projects: [Project] = []
    @State private var showing = false
    @State private var busy = false
    @State private var search = ""
    @State private var opened: Opened?
    @State private var errorText: String?
    struct Opened: Identifiable {
        let id = UUID()
        let item: Project
        let drawing: Drawing
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showing = true } label: {
                        Label("导入本机图纸",systemImage:"square.and.arrow.down")
                            .font(.headline).padding(.vertical,8)
                    }
                } footer: { Text("DWG / DXF · 编辑自动保存到本地工作副本。") }
                Section("本地项目") {
                    if projects.isEmpty { Text("导入第一张图纸后，将在这里显示。").foregroundStyle(.secondary) }
                    ForEach(projects.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { item in
                        Button { load(item:item) } label: {
                            HStack {
                                Image(systemName:"square.3.layers.3d").font(.title2)
                                VStack(alignment:.leading) {
                                    Text(item.name).foregroundStyle(.primary).lineLimit(1)
                                    Text(item.summary).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName:"chevron.right").font(.caption)
                            }
                        }.accessibilityIdentifier("project.\(item.name)")
                    }
                }
                if search.isEmpty {
                    Section("离线示例") {
                        sample("Studio","dwg","平面图与三维面","square.3.layers.3d")
                        sample("Plan","dxf","中文标注与椭圆","text.magnifyingglass")
                        sample("Paragraph","dwg","多行文字排版与混合字体","text.justify.left")
                        sample("Vertical","dxf","中文竖排与列对齐","textformat")
                        sample("MixedHan","dxf","中文大字体与混排","textformat")
                        sample("Stroke","dwg","SHX 笔画与缺字替代","textformat")
                        sample("Alignment","dwg","文字对齐与镜像","text.aligncenter")
                        sample("Notes","dwg","多行文字与图纸说明","text.alignleft")
                        sample("Bearings","dxf","图块圆弧与椭圆测量","circle.dashed")
                        sample("AttributesGB","dwg","中文设备属性","character.book.closed")
                        sample("Attributes","dwg","设备编号与图块属性","tag")
                        sample("Nested","dwg","R2000 图块变换","square.stack.3d.up")
                        sample("Nested","dxf","嵌套图块","square.stack.3d.up")
                        sample("Splines","dxf","三维样条与加权圆弧","scribble")
                        sample("Facets","dxf","倾斜凹面与竖直多边形","pentagon")
                        sample("Classic","dwg","多面网格与曲折网面","square.grid.3x3")
                        sample("Shell","dwg","闭合与开口网格测量","cube.fill")
                        sample("Mesh","dxf","三维网格","cube")
                        sample("Tiles","dxf","嵌套图块与镜像填充","square.on.square")
                        sample("Profiles","dxf","圆弧、椭圆与样条填充","circle.hexagongrid")
                        sample("Gasket","dwg","DWG 圆环与填充","circle.dotted")
                        sample("Gasket","dxf","DXF 圆环与关联孔洞","circle.circle")
                        sample("Islands","dxf","交替、仅外层与忽略孤岛","square.on.square")
                        sample("Gradients","dxf","九种渐变填充","circle.lefthalf.filled")
                        sample("Hatch","dxf","图案、渐变与孔洞","square.grid.3x3")
                        sample("Dimensions","dxf","尺寸标注与箭头","ruler")
                        sample("Surfaces","dxf","斜面、变宽线与视口遮挡","cube.transparent")
                        sample("PaperFills","dxf","视口填充与渐变裁剪","rectangle.inset.filled")
                        sample("Clips","dxf","圆形、凹多边形与椭圆视口","circle.dashed")
                        sample("Views","dxf","旋转视口与分层侧视图","square.stack.3d.up")
                        sample("Sheets","dxf","多布局与视口","rectangle.stack")
                        sample("BlockPaint","dxf","嵌套图块与随块色","square.3.layers.3d")
                        sample("BlockColors","dwg","DWG 图块颜色继承","square.3.layers.3d")
                        sample("Layers","dxf","图层、锁定与对象颜色","square.3.layers.3d")
                    }
                }
            }
            .navigationTitle("OpenCAD")
            .searchable(text:$search,prompt:"搜索本地项目")
            .onOpenURL { url in
                guard url.isFileURL else { return }
                if opened != nil || busy {
                    errorText = "请先返回项目列表，再从“文件”打开新图纸。"
                } else { load(url:url) }
            }
            .disabled(busy)
            .overlay { if busy { ProgressView("正在解析图纸").padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:14)) } }
            .task {
                do { projects = try await Library.shared.list() }
                catch { errorText = error.localizedDescription }
            }
            .fileImporter(isPresented:$showing,allowedContentTypes:[.data]) { result in
                do { load(url:try result.get()) } catch { errorText = error.localizedDescription }
            }
            .fullScreenCover(item:$opened) { state in
                Viewer(item:state.item,drawing:state.drawing)
            }
            .alert("无法打开图纸",isPresented:Binding(get:{errorText != nil},set:{if !$0 {errorText=nil}})) {
                Button("好",role:.cancel) {}
            } message: { Text(errorText ?? "") }
        }
    }
    @ViewBuilder
    private func sample(_ stem: String,_ ext: String,_ title: String,_ icon: String) -> some View {
        if let url = Bundle.main.url(forResource:stem,withExtension:ext) {
            Button { load(url:url) } label: {
                HStack {
                    Label(title,systemImage:icon)
                    Spacer()
                    Text(ext.uppercased()).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }.accessibilityIdentifier("sample.\(stem).\(ext)")
        }
    }
    func load(item: Project? = nil, url: URL? = nil) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                if let item {
                    let drawing = try await Library.shared.open(item)
                    opened = Opened(item:item,drawing:drawing)
                } else if let url {
                    let (project,drawing) = try await Library.shared.importFile(url)
                    projects.insert(project,at:0)
                    opened = Opened(item:project,drawing:drawing)
                }
            } catch { errorText = error.localizedDescription }
        }
    }
}

struct Viewer: View {
    @Environment(\.dismiss) private var close
    let item: Project
    @State var drawing: Drawing
    @State private var curveSource: CurveEdit?
    @State private var propertyTarget: PropertyTarget?
    @State private var selected: Segment?
    @State private var groupSource: Segment?
    @State private var patternSource: Segment?
    @State private var blockSource: Segment?
    @State private var polySource: Polyline?
    @State private var hatchSource: HatchRegion?
    @State private var traceRegion = false
    @State private var hatchCommand = "HATCH "

    private func chooseRegion(_ p: SIMD2<Double>,_ z: Double?) {
        do { hatchSource = try drawing.region(at:p,elevation:z,hidden:hidden,trace:traceRegion) }
        catch { failure = error.localizedDescription }
    }

    private func enterRegion() {
        do {
            let (point,z) = try HatchRegion.coordinates(hatchCommand)
            chooseRegion(point,z)
        } catch { failure = error.localizedDescription }
    }

    private func startRegion(trace: Bool) {
        traceRegion = trace
        if camera.yaw != 0 || camera.pitch != 0 {
            camera = Camera(wireframe:camera.wireframe).fitted(drawing,hidden:hidden,size:canvasSize)
        }
        orbit = false
        hatchCommand = "HATCH "
        pick(.region)
    }
    @State private var dimensionSource: Segment?
    @State private var importedFill: ImportedFill?
    @State private var picking: PickMode?
    private func pick(_ mode: PickMode?) {
        picking = mode
        firstLine = nil
        if mode != nil { ruler = Measurement() }
    }
    @State private var firstLine: Segment?
    @State private var secondLine: Segment?
    @State private var editingText = false
    @State private var adding = false
    @State private var editingSpline = false
    @State private var pickedSpline: CADSpline?
    @State private var exporting = false
    @State private var confirmDimensions = false
    @State private var exportCopy: CADCopy?
    @State private var exportName = ""
    @State private var saving = false
    @State private var failure: String?
    @State private var camera = Camera()
    @State private var canvasSize = CGSize.zero
    @State private var hidden = Set<String>()
    @State private var paper: PaperLayout?
    @State private var layersReady = false
    init(item: Project,drawing: Drawing) {
        self.item = item
        _drawing = State(initialValue:drawing)
        _hidden = State(initialValue:drawing.originalHidden)
    }
    @State private var orbit = false
    @State private var panel = false
    @State private var query = ""
    @State private var ruler = Measurement()
    @State private var marks: [Mark] = []
    @State private var redoMarks: [Mark] = []
    @State private var notesReady = false
    @State private var pen: Mark.Tool?
    @GestureState private var drag = CGSize.zero
    @GestureState private var scale: CGFloat = 1

    private func prepareExport(_ ext: String,snapshotDimensions: Bool = false) {
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                exportCopy = try await Library.shared.export(item,scene:drawing,target:ext,snapshotDimensions:snapshotDimensions)
                exportName = (item.name as NSString).deletingPathExtension + "-副本." + ext
                exporting = true
            } catch { failure = error.localizedDescription }
        }
    }

    private func undoNote() {
        guard let mark = marks.last else { return }
        saveMarks(Array(marks.dropLast()),redo:redoMarks+[mark])
    }

    private func redoNote() {
        guard let mark = redoMarks.last else { return }
        saveMarks(marks+[mark],redo:Array(redoMarks.dropLast()))
    }

    private func saveMarks(_ next: [Mark],redo: [Mark] = []) {
        guard notesReady && !saving else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                try await Library.shared.persist(next,for:item)
                marks = next
                redoMarks = redo
            } catch { failure = error.localizedDescription }
        }
    }
    private func save(_ history: History) {
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                drawing = try await Library.shared.save(history,item:item,source:drawing)
                ruler = Measurement()
                camera = Camera(wireframe:camera.wireframe).fitted(drawing,hidden:hidden,size:canvasSize)
                pick(nil)
            } catch { failure = error.localizedDescription }
        }
    }

    private var editBar: some View {
        HStack {
            if pen != nil {
                Label("批注",systemImage:"pencil.tip")
                Spacer()
                Button(action:undoNote) { Image(systemName:"arrow.uturn.backward").frame(width:44,height:44) }
                    .accessibilityLabel("撤销批注").accessibilityIdentifier("notes.undo").disabled(marks.isEmpty)
                Button(action:redoNote) { Image(systemName:"arrow.uturn.forward").frame(width:44,height:44) }
                    .accessibilityLabel("重做批注").accessibilityIdentifier("notes.redo").disabled(redoMarks.isEmpty)
                Spacer()
                Button("完成批注") { pen = nil }.accessibilityIdentifier("notes.done")
            } else {
            Button {
                pen = .ink
                if camera.yaw != 0 || camera.pitch != 0 {
                    camera = Camera(wireframe:camera.wireframe).fitted(drawing,hidden:hidden,size:canvasSize)
                }
                orbit = false
                pick(nil)
                ruler = Measurement()
            } label: { Label("批注",systemImage:"pencil.tip").frame(minHeight:44) }
                .disabled(!notesReady).accessibilityIdentifier("viewer.notes")
            if let picking {
                Button(picking == .region ? "取消取点" : "取消选线") { pick(nil) }
                if picking == .region && traceRegion {
                    Text("轻点直线或圆弧围成的区域").font(.caption)
                } else {
                    Text(picking == .pair && firstLine != nil ? "选边界直线、圆或圆弧" : picking.rawValue).font(.caption)
                }
            } else {
                Button("绘制") { adding = true }.accessibilityIdentifier("viewer.draw")
                Menu("编辑") {
                    Button("图层管理") { propertyTarget = PropertyTarget(line:nil) }
                    Button("文字编辑与替换") { editingText = true }
                        .disabled(!drawing.labels.contains { $0.textID != nil })
                    Button("对象属性") { pick(.properties) }
                    Button("圆与圆弧") { pick(.curve) }.disabled(drawing.circles.isEmpty && drawing.arcs.isEmpty)
                    Button("多选变换") { pick(.group) }
                    Button("单条直线") { pick(.line) }
                    Menu("样条曲线") {
                        Button("点选编辑") { pick(.spline) }.disabled(drawing.splines.isEmpty)
                        Button("列表选择与拟合") { pickedSpline = nil; editingSpline = true }
                    }
                    Button("多段线与顶点") { pick(.poly) }.disabled(drawing.polylines.isEmpty)
                    Button("尺寸标注") { pick(.dimension) }
                    Button("拼接边界填充") { startRegion(trace:true) }.disabled(drawing.lines.isEmpty)
                    Button("点选区域填充") { startRegion(trace:false) }
                        .disabled(drawing.circles.isEmpty && !drawing.polylines.values.contains { $0.closed })
                    Button("创建或修改填充") { pick(.hatch) }.disabled(drawing.circles.isEmpty && !drawing.polylines.values.contains { $0.closed })
                    if !drawing.importedHatches.isEmpty {
                        Menu("调整原图填充") {
                            ForEach(drawing.hatches.compactMap { $0.original }) { fill in
                                Button("\(fill.outer.layer) · #\(fill.id) · \(fill.spec.style.rawValue)") {
                                    importedFill = fill
                                }
                            }
                        }
                    }
                    Button("图块与块内直线") { pick(.block) }.disabled(drawing.blocks.isEmpty)
                    Button("创建或修改阵列") { pick(.array) }
                    Button("修剪、延伸、倒角、圆角") { pick(.pair) }
                }
            }
            Spacer()
            Button("撤销") {
                var state = drawing.history
                if let last = state.done.popLast() { state.redo.append(last); save(state) }
            }.disabled(drawing.history.done.isEmpty).accessibilityIdentifier("viewer.undo")
            Button("重做") {
                var state = drawing.history
                if let last = state.redo.popLast() { state.done.append(last); save(state) }
            }.disabled(drawing.history.redo.isEmpty).accessibilityIdentifier("viewer.redo")
            }
        }.padding(.horizontal)
    }

    private func adjusted(_ translation: CGSize, _ magnification: CGFloat) -> Camera {
        var result = camera
        result.zoom = min(2000,max(0.02,camera.zoom*Double(magnification)))
        let ratio = CGFloat(result.zoom/camera.zoom)
        result.offset.width *= ratio
        result.offset.height *= ratio
        if orbit {
            result.yaw += Double(translation.width)*0.01
            result.pitch += Double(translation.height)*0.01
        } else {
            result.offset.width += translation.width
            result.offset.height += translation.height
        }
        return result
    }
    private func handleTap(_ point: CGPoint,size: CGSize) {
        if let picking {
            if picking == .region {
                guard camera.yaw == 0 && camera.pitch == 0 && !orbit else {
                    failure = "请切换到俯视平移模式再取点。"
                    return
                }
                chooseRegion(camera.model(point,in:drawing,size:size),nil)
                return
            }
            guard let picked = camera.pickLine(point,in:drawing,size:size,hidden:hidden,mode:picking) else {
                failure = picking.rawValue; return
            }
            guard drawing.editable(picked.layer,block:picked.block) else {
                failure = "所选对象或所属图块位于锁定图层，可查看和测量。"
                return
            }
            if picking != .array && drawing.owners[drawing.arrayID(picked)] != nil {
                failure = "这是关联阵列成员。请编辑源图元，或通过“创建或修改阵列”解除关联。"
                return
            }
            if picking == .group {
                groupSource = picked
            } else if picking == .curve {
                curveSource = CurveEdit(in:drawing,id:picked.id)
            } else if picking == .properties {
                propertyTarget = PropertyTarget(line:picked)
            } else if picking == .dimension {
                dimensionSource = picked
            } else if picking == .hatch {
                if let path = drawing.polylines[picked.id] ?? drawing.circles[picked.id]?.boundary(id:picked.id,layer:picked.layer) {
                    hatchSource = HatchRegion(path:path)
                }
            } else if picking == .spline {
                pickedSpline = drawing.splines[picked.id]
                editingSpline = true
            } else if picking == .poly {
                polySource = drawing.polylines[picked.id]
            } else if picking == .block {
                blockSource = picked
            } else if picking == .array {
                let source = drawing.owners[picked.id] ?? drawing.arrayRoots[picked.id] ?? picked.id
                patternSource = drawing.arrayObjects([source])[source]
            } else if picking != .pair { selected = picked }
            else if firstLine == nil { firstLine = picked }
            else if firstLine?.id == picked.id { failure = "请选择不同的边界图元" }
            else { secondLine = picked }
            return
        }
        guard ruler.mode != .off else { return }
        ruler.tap(point,camera:camera,drawing:drawing,size:size,hidden:hidden)
    }

    private var canvasSummary: String {
        let stats = String(format:"缩放 %.5g 倍，%d 条线段，%d 个面",camera.zoom,drawing.lines.count,drawing.faces.count)
        let orientation = String(format:"水平 %.1f°，俯仰 %.1f°",camera.yaw*180/Double.pi,camera.pitch*180/Double.pi)
        return stats + "，" + orientation + (camera.wireframe ? "，线框" : "") + "，\(marks.count) 条批注"
    }

    private var drawingCanvas: some View {
        GeometryReader { proxy in
          Viewport(drawing:drawing,hidden:hidden,camera:adjusted(drag,scale))
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("图纸画布")
            .accessibilityIdentifier("viewer.canvas")
            .accessibilityValue(canvasSummary)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: camera = adjusted(.zero,1.25)
                case .decrement: camera = adjusted(.zero,0.8)
                @unknown default: break
                }
            }
            .onAppear {
                canvasSize = proxy.size
                camera = Camera(wireframe:camera.wireframe).fitted(drawing,hidden:hidden,size:proxy.size)
            }
            .onChange(of:proxy.size) { size in
                let old = min(canvasSize.width,canvasSize.height)
                if old > 0 {
                    let ratio = min(size.width,size.height)/old
                    camera.offset.width *= ratio
                    camera.offset.height *= ratio
                }
                canvasSize = size
            }
            .overlay { TextOverlay(drawing:drawing,camera:adjusted(drag,scale),hidden:hidden,query:query) }
            .overlay { Ruler(camera:adjusted(drag,scale),drawing:drawing,value:ruler) }
            .contentShape(Rectangle())
            .gesture(DragGesture().updating($drag) { v,state,_ in state = v.translation }
                .onEnded { camera = adjusted($0.translation,1) })
            .simultaneousGesture(MagnificationGesture().updating($scale) { v,state,_ in state = v }
                .onEnded { camera = adjusted(.zero,$0) })
            .onTapGesture { handleTap($0,size:proxy.size) }
            .overlay {
                if drawing.lines.isEmpty && drawing.labels.isEmpty && drawing.faces.isEmpty && drawing.hatches.isEmpty { Button("无可预览内容 · 查看报告") { panel = true } }
            }
            .overlay {
                if camera.yaw == 0 && camera.pitch == 0 && !orbit {
                    Markup(drawing:drawing,camera:adjusted(drag,scale),marks:marks,tool:pen) { mark in
                        saveMarks(marks + [mark])
                    }
                }
            }
        }
    }

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Button { close() } label: { Image(systemName:"chevron.backward").frame(width:44,height:44) }
                    .accessibilityLabel("返回本地项目").accessibilityIdentifier("viewer.close")
                Text(item.name).lineLimit(1).truncationMode(.middle).font(.headline)
                Spacer()
                if !drawing.layouts.isEmpty {
                    Menu {
                        ForEach(drawing.layouts) { layout in
                            Button(layout.name) { paper = layout }
                        }
                    } label: {
                        Image(systemName:"rectangle.stack").frame(width:38,height:44)
                    }.accessibilityLabel("查看布局")
                }
                Button("图层与报告") { panel = true }.accessibilityIdentifier("viewer.report")
                Menu {
                    Button("导出 DWG 副本") { prepareExport("dwg") }
                    Button("导出 DXF 副本") {
                        if !drawing.dimensions.isEmpty && item.url.pathExtension.lowercased() == "dxf" {
                            confirmDimensions = true
                        } else { prepareExport("dxf") }
                    }
                } label: {
                    Image(systemName:"square.and.arrow.up").frame(width:38,height:44)
                }.accessibilityLabel("导出副本")
            }.padding(.trailing)
            if !drawing.omissions.isEmpty || drawing.warning != 0 {
                Button { panel = true } label: {
                    Label("预览可能不完整 · 查看报告",systemImage:"exclamationmark.triangle")
                        .frame(maxWidth:.infinity).padding(9).background(.orange.opacity(0.14))
                }.foregroundStyle(.orange).font(.subheadline)
            }
            drawingCanvas
            if ruler.mode != .off {
                MeasurementBar(ruler:$ruler,hasFaces:!drawing.faces.isEmpty,hasCurves:!drawing.curves.isEmpty || !drawing.splines.isEmpty || drawing.hasBlockSplines)
            }
            if picking == .region {
                HStack {
                    TextField("HATCH x,y 标高",text:$hatchCommand)
                        .textFieldStyle(.roundedBorder).autocorrectionDisabled().onSubmit(enterRegion)
                    Button("按坐标选择",action:enterRegion)
                }.padding(.horizontal)
            }
            editBar
            if pen == nil {
            Picker("测量",selection:$ruler.mode) {
                ForEach(MeasureMode.allCases.filter { !drawing.faces.isEmpty || !$0.usesFaces },id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).padding(.horizontal).padding(.top,8)
                .onChange(of:ruler.mode) { mode in
                    if mode != .off { pick(nil) }
                    ruler = Measurement(mode:mode)
                }
            HStack {
                Button { orbit = false } label: { Label("平移",systemImage:"hand.draw") }.tint(orbit ? .gray : .mint)
                Spacer()
                Button { orbit = true } label: { Label("旋转",systemImage:"rotate.3d") }.tint(orbit ? .mint : .gray).accessibilityIdentifier("viewer.orbit")
                Spacer()
                Button { camera = Camera(wireframe:camera.wireframe).fitted(drawing,hidden:hidden,size:canvasSize); orbit = false } label: { Label("全图",systemImage:"viewfinder") }.accessibilityIdentifier("viewer.fit")
                Spacer()
                if !drawing.faces.isEmpty {
                    Button { camera.wireframe.toggle() } label: {
                        Image(systemName:camera.wireframe ? "cube.transparent.fill" : "cube.transparent")
                            .frame(width:44,height:44)
                    }.tint(camera.wireframe ? .mint : .gray)
                        .accessibilityLabel("线框显示").accessibilityIdentifier("viewer.wireframe")
                        .accessibilityValue(camera.wireframe ? "开" : "关")
                    Spacer()
                }
                Menu {
                    ForEach(StandardView.allCases,id:\.self) { view in
                        Button(view.rawValue) {
                            var next = view.camera
                            next.wireframe = camera.wireframe
                            camera = next.fitted(drawing,hidden:hidden,size:canvasSize)
                            orbit = false
                        }
                    }
                } label: { Image(systemName:"cube").frame(width:40,height:40) }.accessibilityLabel("标准视图").accessibilityIdentifier("viewer.views")
            }.padding()
            } else {
                Picker("批注工具",selection:Binding(get:{ pen ?? .ink },set:{ pen = $0 })) {
                    ForEach(Mark.Tool.allCases,id:\.self) { tool in
                        Text(tool.rawValue).tag(tool)
                    }
                }.pickerStyle(.segmented).padding(.horizontal)
                Text("\(marks.count) 条二维批注 · 仅保存在本机").font(.caption).padding()
                    .accessibilityIdentifier("notes.count")
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of:hidden) { value in
            ruler = Measurement(mode:ruler.mode)
            pick(nil)
            guard layersReady else { return }
            Task {
                do { try await Library.shared.persistLayers(value,for:item) }
                catch { failure = "图层设置未能保存。" }
            }
        }
        .task {
            do {
                hidden = try await Library.shared.hiddenLayers(for:item,fallback:drawing.originalHidden)
                camera = Camera(wireframe:camera.wireframe).fitted(drawing,hidden:hidden,size:canvasSize)
            } catch { failure = "无法读取图层设置，已使用原图状态。" }
            layersReady = true
            do {
                marks = try await Library.shared.notes(for:item)
                notesReady = true
            } catch { failure = "批注读取失败，已保护原记录。" }
        }
        .disabled(saving)
        .fullScreenCover(item:$paper) { layout in
            PaperPanel(item:item,model:drawing,hidden:hidden,layout:layout)
        }
        .sheet(item:$secondLine,onDismiss:{ pick(nil) }) { line in
            if let firstLine {
                PairPanel(first:firstLine,second:line,drawing:drawing) { edit in
                    var state = drawing.history
                    state.done.append(edit)
                    state.redo.removeAll()
                    save(state)
                }
            }
        }
        .confirmationDialog("导出非关联尺寸？",isPresented:$confirmDimensions,titleVisibility:.visible) {
            Button("导出带非关联尺寸的 DXF") { prepareExport("dxf",snapshotDimensions:true) }
            Button("取消",role:.cancel) {}
        } message: {
            Text("副本保留尺寸对象、图形与当前读数。更改副本中的源图元后，尺寸不会自动更新。本机项目仍保留关联，批注不会导出。")
        }
        .fileExporter(isPresented:$exporting,document:exportCopy,contentType:.data,defaultFilename:exportName) { result in
            exportCopy = nil
            if case let .failure(error) = result { failure = error.localizedDescription }
        }
        .sheet(item:$curveSource,onDismiss:{ pick(nil) }) { source in
            CurvePanel(source:source) { change in
                var history = drawing.history
                history.done.append(Edit(curve:change))
                history.redo.removeAll()
                save(history)
            }
        }
        .sheet(item:$propertyTarget,onDismiss:{ pick(nil) }) { target in
            PropertiesPanel(drawing:drawing,line:target.line,dwg:item.url.pathExtension.lowercased() == "dwg") { change in
                var state = drawing.history
                state.done.append(Edit(properties:change))
                state.redo.removeAll()
                if change.object != nil || change.create { hidden.remove(change.layer) }
                save(state)
            }
        }
        .sheet(isPresented:$editingText) {
            TextPanel(drawing:drawing,commit:{ edit in
                var state = drawing.history
                state.done.append(edit)
                state.redo.removeAll()
                editingText = false
                save(state)
            }) { label in
                query = label.displayText
                hidden.remove(label.layer)
                camera = Camera.focused(label,in:drawing,size:canvasSize)
                orbit = false
                editingText = false
            }
        }
        .sheet(isPresented:$editingSpline,onDismiss:{ pick(nil); pickedSpline = nil }) {
            SplinePanel(drawing:drawing,initial:pickedSpline) { spline in
                var state = drawing.history
                state.done.append(Edit(spline:spline,replacingOriginal:drawing.baseSplines[spline.id] != nil))
                state.redo.removeAll()
                editingSpline = false
                hidden.remove(spline.layer)
                save(state)
            }
        }
        .sheet(isPresented:$adding) {
            DrawPanel(drawing:drawing,hidden:hidden) { edit,layer in
                var state = drawing.history
                state.done.append(edit)
                state.redo.removeAll()
                hidden.remove(layer)
                save(state)
            }
        }
        .sheet(item:$dimensionSource,onDismiss:{ pick(nil) }) { line in
            DimensionPanel(line:line,curve:CurveEdit(in:drawing,id:line.id),existing:drawing.dimensions[line.id] ?? [:]) { change in
                var state = drawing.history
                state.done.append(Edit(dimension:change))
                state.redo.removeAll()
                save(state)
            }
        }
        .sheet(item:$importedFill) { fill in
            HatchPanel(item:item,source:fill,drawing:drawing,dwg:item.url.pathExtension.lowercased() == "dwg") { change in
                var state = drawing.history
                state.done.append(Edit(hatch:change))
                state.redo.removeAll()
                save(state)
            }
        }
        .sheet(item:$hatchSource,onDismiss:{ pick(nil) }) { shape in
            HatchPanel(item:item,region:shape,drawing:drawing,dwg:item.url.pathExtension.lowercased() == "dwg") { change in
                var state = drawing.history
                state.done.append(Edit(hatch:change))
                state.redo.removeAll()
                save(state)
            }
        }
        .sheet(item:$polySource,onDismiss:{ pick(nil) }) { shape in
            PolyPanel(source:shape,others:drawing.polylines,restriction:drawing.breakRestriction(shape.id)) { change in
                var state = drawing.history
                state.done.append(Edit(poly:change))
                state.redo.removeAll()
                save(state)
            }
        }
        .sheet(item:$blockSource,onDismiss:{ pick(nil) }) { line in
            if let index = line.block {
                BlockPanel(drawing:drawing,line:line,index:index) { edit in
                    var state = drawing.history
                    state.done.append(edit)
                    state.redo.removeAll()
                    save(state)
                }
            }
        }
        .sheet(item:$groupSource,onDismiss:{ pick(nil) }) { line in
            GroupPanel(source:line,drawing:drawing,hidden:hidden,camera:camera) { edit in
                var state = drawing.history
                state.done.append(edit)
                state.redo.removeAll()
                save(state)
            }
        }
        .sheet(item:$patternSource,onDismiss:{ pick(nil) }) { line in
            PatternPanel(source:line,previous:drawing.patterns[line.id],drawing:drawing,hidden:hidden,camera:camera) { edit in
                var state = drawing.history
                state.done.append(edit)
                state.redo.removeAll()
                save(state)
            }
        }
        .sheet(item:$selected) { line in
            MovePanel(selection:line) { move in
                var state = drawing.history
                state.done.append(move)
                state.redo.removeAll()
                save(state)
            }
        }
        .alert("编辑提示",isPresented:Binding(get:{failure != nil},set:{if !$0 {failure=nil}})) {
            Button("好",role:.cancel) {}
        } message: { Text(failure ?? "") }
        .tint(.mint)
        .sheet(isPresented:$panel) {
            NavigationStack {
                List {
                    Section("模型空间 · 图纸预览") {
                        Text("未匹配 SHX 的文字使用系统字体近似显示。线宽、颜色、布局、部分图块属性及细分曲面未完整还原。")
                        Text("原图尺寸按保存的标注图形显示，不随本地改动重算。新增尺寸会随源直线、圆或圆弧更新。")
                        Text("支持同格式原样副本、部分文本 DXF 编辑以及 AC1015 DWG 的部分直线、圆和圆弧写回。DWG 缩略图和范围缓存保留原值，重开后请使用全图。部分填充支持同格式导出。批注仅留在本机。")
                        if drawing.warning != 0 { Text("解析警告码 \(drawing.warning)，以下统计可能不完整。").foregroundStyle(.orange) }
                    }
                    if query.isEmpty && !drawing.labels.isEmpty {
                        Section("文字样式") {
                            NavigationLink("字体与替代显示") {
                                FontReport(item:item,drawing:$drawing)
                            }.disabled(saving)
                        }
                    }
                    if query.isEmpty && drawing.labels.contains(where:{ $0.attributeTag != nil }) {
                        Section("图块属性") {
                            NavigationLink("按实例查看属性") {
                                AttributeList(drawing:drawing,commit:{ edit in
                                    var next = drawing.history
                                    next.done.append(edit)
                                    next.redo.removeAll()
                                    panel = false
                                    save(next)
                                }) { label in
                                    query = label.text
                                    hidden.remove(label.layer)
                                    if let block = label.block {
                                        for i in drawing.ancestry(block) { hidden.remove(drawing.blocks[i].layer) }
                                    }
                                    camera = Camera.focused(label,in:drawing,size:canvasSize)
                                    orbit = false
                                    panel = false
                                }
                            }
                        }
                    }
                    if !query.isEmpty {
                        Section("匹配文字 · 点选定位并高亮") {
                            ForEach(drawing.labels.indices.filter { drawing.labels[$0].matches(query) }, id:\.self) { index in
                                Button(drawing.labels[index].searchTitle) {
                                    hidden.remove(drawing.labels[index].layer)
                                    if let block = drawing.labels[index].block {
                                        for i in drawing.ancestry(block) { hidden.remove(drawing.blocks[i].layer) }
                                    }
                                    camera = Camera.focused(drawing.labels[index],in:drawing,size:canvasSize)
                                    orbit = false
                                    panel = false
                                }
                            }
                        }
                    }
                    Section("未显示的对象 · 图层与类型") {
                        if drawing.omissions.isEmpty { Text("未记录到跳过的对象") }
                        ForEach(drawing.omissions.keys.sorted(),id:\.self) { name in
                            LabeledContent(name,value:String(drawing.omissions[name] ?? 0))
                        }
                    }
                    Section("可见图层") {
                        Button("恢复原图可见性") { hidden = drawing.originalHidden }
                        Button("显示所有图层") { hidden = [] }
                        if drawing.invisibleCount > 0 {
                            Text("原图另有 \(drawing.invisibleCount) 个不可见对象，图层开关不会显示它们。").font(.caption)
                        }
                        ForEach(drawing.layers,id:\.self) { layer in
                            Toggle(isOn:Binding(get:{ !hidden.contains(layer) },set:{ on in
                                if on { hidden.remove(layer) } else { hidden.insert(layer) }
                            })) {
                                HStack {
                                    Circle().fill(LayerInfo.color(drawing.layerInfo[layer]?.rgb ?? 0xffffff))
                                        .frame(width:12,height:12)
                                    VStack(alignment:.leading) {
                                        Text(layer)
                                        if let info = drawing.layerInfo[layer], !info.status.isEmpty {
                                            Text("原图 · " + info.status).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            .contextMenu {
                                Button("仅显示此图层") { hidden = Set(drawing.layers).subtracting([layer]) }
                            }
                        }
                    }
                }.navigationTitle("图纸报告")
                    .searchable(text:$query,prompt:"搜索文字、属性名或属性值")
                    .toolbar { Button("完成") { panel = false }.accessibilityIdentifier("report.done") }
            }
        }
    }
}
