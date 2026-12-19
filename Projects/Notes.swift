import Foundation

struct Mark: Codable, Identifiable {
    enum Tool: String, CaseIterable, Codable {
        case ink = "手写", arrow = "箭头", ellipse = "圈选", label = "文字"
    }
    let id: UUID
    let tool: Tool
    let points: [SIMD2<Double>]
    let text: String
}

extension Library {
    func notes(for project: Project) throws -> [Mark] {
        let path = project.url.appendingPathExtension("marks.json")
        guard FileManager.default.fileExists(atPath:path.path) else { return [] }
        return try JSONDecoder().decode([Mark].self,from:Data(contentsOf:path))
    }

    func persist(_ notes: [Mark], for project: Project) throws {
        let data = try JSONEncoder().encode(notes)
        try data.write(to:project.url.appendingPathExtension("marks.json"), options:.atomic)
    }
}
