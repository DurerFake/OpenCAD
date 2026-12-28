import Foundation
import SQLite3

struct Project: Identifiable {
    let id: String
    let name: String
    let url: URL
    var summary: String {
        let info = try? url.resourceValues(forKeys:[.fileSizeKey,.creationDateKey])
        let size = ByteCountFormatter.string(fromByteCount:Int64(info?.fileSize ?? 0),countStyle:.file)
        let date = info?.creationDate?.formatted(date:.abbreviated,time:.shortened) ?? "本机"
        return "\(size) · \(date) · \(id.prefix(4))"
    }
}

// Serialize native file operations and keep security-scoped URLs only during import.
actor Library {
    static let shared = Library()
    private var db: OpaquePointer?
    private let root: URL = {
        let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        #if targetEnvironment(simulator)
        // A UI test relaunches with the same sandbox subdirectory to check
        // persistence without changing the developer's simulator projects.
        if let raw = ProcessInfo.processInfo.environment["OPENCAD_UI_LIBRARY"],
           let run = UUID(uuidString:raw) {
            return support.appendingPathComponent("OpenCAD-UI-"+run.uuidString,isDirectory:true)
        }
        #endif
        return support.appendingPathComponent("OpenCAD",isDirectory:true)
    }()

    private func connect() throws {
        if db != nil { return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(root.appendingPathComponent("projects.sqlite").path, &handle) == SQLITE_OK,
              sqlite3_exec(handle, "CREATE TABLE IF NOT EXISTS projects(id TEXT PRIMARY KEY, name TEXT NOT NULL); CREATE TABLE IF NOT EXISTS edits(id TEXT PRIMARY KEY, payload BLOB NOT NULL)", nil,nil,nil) == SQLITE_OK else {
            sqlite3_close(handle)
            throw CADFailure(reason: "无法打开项目索引")
        }
        db = handle
    }

    func list() throws -> [Project] {
        try connect()
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db,"SELECT id,name FROM projects ORDER BY rowid DESC",-1,&s,nil) == SQLITE_OK else {
            throw CADFailure(reason: "无法读取项目列表")
        }
        defer { sqlite3_finalize(s) }
        var items: [Project] = []
        while sqlite3_step(s) == SQLITE_ROW {
            let id = String(cString: sqlite3_column_text(s,0))
            let name = String(cString: sqlite3_column_text(s,1))
            items.append(Project(id:id,name:name,url:root.appendingPathComponent(id)))
        }
        return items
    }

    func store(_ data: Data, for id: String) throws {
        try connect()
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard data.count < Int32.max,
              sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO edits VALUES (?,?)",-1,&s,nil) == SQLITE_OK,
              sqlite3_bind_text(s,1,id,-1,transient) == SQLITE_OK,
              data.withUnsafeBytes({ sqlite3_bind_blob(s,2,$0.baseAddress,Int32($0.count),transient) }) == SQLITE_OK,
              sqlite3_step(s) == SQLITE_DONE else { throw CADFailure(reason:"自动保存失败，保留上次成功的版本") }
    }

    func open(_ item: Project) throws -> Drawing {
        try connect()
        let source = try Drawing.load(item.url)
        loadFonts(item,source:source)
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db,"SELECT payload FROM edits WHERE id=?",-1,&s,nil) == SQLITE_OK,
              sqlite3_bind_text(s,1,item.id,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) == SQLITE_OK
        else { throw CADFailure(reason:"无法查询编辑记录") }
        let status = sqlite3_step(s)
        if status == SQLITE_DONE { return source }
        guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(s,0) else {
            throw CADFailure(reason:"编辑记录不可用")
        }
        let data = Data(bytes:bytes,count:Int(sqlite3_column_bytes(s,0)))
        return try source.replay(JSONDecoder().decode(History.self,from:data))
    }

    func importFile(_ url: URL) throws -> (Project,Drawing) {
        try connect()
        let ext = url.pathExtension.lowercased()
        guard ["dwg","dxf","dxfb"].contains(ext) else { throw CADFailure(reason:"请选择 DWG 或 DXF 文件") }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let id = UUID().uuidString + "." + ext
        let item = Project(id:id, name:url.lastPathComponent, url:root.appendingPathComponent(id))
        try FileManager.default.copyItem(at:url,to:item.url)
        do {
            let result = try Drawing.load(item.url)
            var s: OpaquePointer?
            defer { sqlite3_finalize(s) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_prepare_v2(db,"INSERT INTO projects VALUES (?,?)",-1,&s,nil) == SQLITE_OK,
                  sqlite3_bind_text(s,1,id,-1,transient) == SQLITE_OK,
                  sqlite3_bind_text(s,2,item.name,-1,transient) == SQLITE_OK,
                  sqlite3_step(s) == SQLITE_DONE else { throw CADFailure(reason:"无法保存项目索引") }
            return (item,result)
        } catch {
            try? FileManager.default.removeItem(at:item.url)
            throw error
        }
    }
}
