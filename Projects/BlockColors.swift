import Foundation

// Capture runs in the unedited display lists. The same block definition
// handle may occur under several INSERTs with different controlling layers.
struct BlockColors {
    private struct Run {
        let source: String
        let lines, labels, faces: Range<Int>
    }
    private var runs = [Run]()
    private var start = (0,0,0)
    private(set) var source: String?

    mutating func begin(_ next: String?, lines: Int, labels: Int, faces: Int) {
        guard next != source else { return }
        if let source, start != (lines,labels,faces) {
            runs.append(Run(source:source,lines:start.0..<lines,
                            labels:start.1..<labels,faces:start.2..<faces))
        }
        start = (lines,labels,faces)
        source = next
    }

    // Apply final colors once before any commands reorder or duplicate
    // geometry. Both ordinary and linked copies retain the same INSERT
    // inheritance, even when a later command recolors the parent layer.
    func resolve(_ history: History,in drawing: Drawing) {
        guard !runs.isEmpty else { return }
        var colors = [String:UInt32]()
        for edit in history.done {
            if let change = edit.properties, change.object == nil, let rgb = change.rgb {
                colors[change.layer] = rgb
            }
        }
        guard !colors.isEmpty else { return }
        for run in runs {
            guard let rgb = colors[run.source] else { continue }
            for i in run.lines { drawing.lines[i].rgb = rgb }
            for i in run.labels { drawing.labels[i].rgb = rgb }
            for i in run.faces { drawing.faces[i].rgb = rgb }
        }
    }
}
