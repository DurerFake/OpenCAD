import SwiftUI
import UniformTypeIdentifiers

struct PatternBrowser: View {
    let item: Project
    let choose: (PATCatalog.Entry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var catalogs = [PATCatalog]()
    @State private var examples: PATCatalog?
    @State private var active: UUID?
    @State private var expanded: Int?
    @State private var query = ""
    @State private var importing = false
    @State private var page = 0
    @State private var busy = false
    @State private var error: String?
    @State private var confirming = false

    private var current: PATCatalog? {
        catalogs.first { $0.id == active } ?? examples
    }

    private func load(_ result: Result<URL,Error>) {
        guard case .success(let url) = result else {
            if case .failure(let failure) = result { error = failure.localizedDescription }
            return
        }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let file = try await Library.shared.addPatterns(item,url:url,page:page)
                if !catalogs.contains(where:{ $0.id == file.id }) { catalogs.append(file) }
                active = file.id
                query = ""
                expanded = nil
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }

    private func remove(_ id: UUID) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                try await Library.shared.removePatterns(item,id:id)
                catalogs.removeAll { $0.id == id }
                active = nil
                expanded = nil
                query = ""
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }

    private var files: some View {
        Section {
            Picker("图案库",selection:$active) {
                Text("内置图案").tag(nil as UUID?)
                ForEach(catalogs) { file in
                    Text(file.name+" · "+String(file.id.uuidString.prefix(4))).tag(Optional(file.id))
                }
            }.onChange(of:active) { _ in expanded = nil; query = "" }
            Menu("从本机导入 PAT") {
                Button("UTF-8 或 ASCII") { page = 0; importing = true }
                Button("简体中文 GBK") { page = 39; importing = true }
                Button("繁体中文 Big5") { page = 41; importing = true }
            }
            if let id = active {
                Button("移除当前图案库",role:.destructive) { confirming = true }
                    .confirmationDialog("保留已有填充，仅移除本项目的图案库副本。",isPresented:$confirming,titleVisibility:.visible) {
                        Button("移除图案库",role:.destructive) { remove(id) }
                        Button("取消",role:.cancel) {}
                    }
            }
            if let error { Text(error).foregroundStyle(.orange) }
        } footer: {
            Text("单个文件上限 1 MB。图案库仅存本项目，选用的图案会随填充单独保存。")
        }
    }

    @ViewBuilder private func patterns(_ file: PATCatalog) -> some View {
        let matches = file.entries.filter { $0.matches(query) }
        Section("图案 \(matches.count) / \(file.entries.count)") {
            if !file.rejected.isEmpty {
                let lines = file.rejected.prefix(8).map { String($0) }.joined(separator:"、")
                Text("已跳过 \(file.rejected.count) 个无效图案，起始行 \(lines)\(file.rejected.count > 8 ? "…" : "")。")
                    .font(.caption).foregroundStyle(.orange)
            }
            if matches.isEmpty { Text("没有匹配的图案").foregroundStyle(.secondary) }
            ForEach(matches) { entry in
                VStack(alignment:.leading,spacing:8) {
                    Button {
                        expanded = expanded == entry.id ? nil : entry.id
                    } label: {
                        HStack {
                            VStack(alignment:.leading) {
                                Text(entry.name).font(.headline)
                                if !entry.note.isEmpty { Text(entry.note).font(.caption).lineLimit(2) }
                            }
                            Spacer()
                            Text("第 \(entry.id) 行").foregroundStyle(.secondary).font(.caption)
                            Image(systemName:expanded == entry.id ? "chevron.up" : "chevron.down")
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if expanded == entry.id {
                        PatternSample(entry:entry).id(file.id)
                        Button("使用此图案") { choose(entry); dismiss() }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    var body: some View {
        List {
            files
            if let current { patterns(current) }
        }
        .navigationTitle("PAT 图案库")
        .searchable(text:$query,prompt:"搜索名称或说明")
        .fileImporter(isPresented:$importing,allowedContentTypes:[.data],onCompletion:load)
        .disabled(busy)
        .overlay { if busy { ProgressView("读取图案库") } }
        .task {
            busy = true
            defer { busy = false }
            do {
                examples = try PATCatalog.examples()
                catalogs = try await Library.shared.catalogs(item)
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct PatternSample: View {
    let entry: PATCatalog.Entry
    @State private var sample: Hatch?
    @State private var finished = false

    var body: some View {
        Group {
            if let sample, !sample.strokes.isEmpty {
                Canvas { context,size in
                    let span = sample.bounds[1].x-sample.bounds[0].x
                    let scale = Double(min(size.width,size.height))/span
                    func project(_ p: SIMD3<Double>) -> CGPoint {
                        CGPoint(x:size.width/2+p.x*scale,y:size.height/2-p.y*scale)
                    }
                    var ink = Path()
                    for i in stride(from:0,to:sample.strokes.count,by:2) {
                        ink.move(to:project(sample.strokes[i]))
                        ink.addLine(to:project(sample.strokes[i+1]))
                    }
                    context.stroke(ink,with:.color(.mint),style:StrokeStyle(lineWidth:1.3,lineCap:.round))
                }.frame(height:156).background(Color.black.opacity(0.86),in:RoundedRectangle(cornerRadius:10))
            } else if finished {
                Text("此图案无法生成缩略图，请在实际边界上预览。").font(.caption)
            } else { ProgressView() }
        }
        .task {
            let entry = self.entry
            let result = await Task.detached(priority:.userInitiated) { try? entry.sample() }.value
            if !Task.isCancelled { sample = result; finished = true }
        }
    }
}
