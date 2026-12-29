import Foundation

// Row and column identify a grid position even when the number of columns
// changes. Polar and path arrays use row zero and the ordinal as column.
// Member zero denotes the primary source, whose actual handle lives on Edit.
struct PatternCell: Hashable, Codable {
    let row, column: Int
    let member: UInt64
}

extension LinePattern {
    var width: Int { members.count+1 }

    func cell(at index: Int) -> PatternCell {
        let slot = 1+index/width, member = index%width
        let columns = max(count,1)
        return PatternCell(row:mode == .grid ? slot/columns : 0,
                           column:mode == .grid ? slot%columns : slot,
                           member:member == 0 ? 0 : members[member-1])
    }

    var activeIndices: [Int] {
        guard let omitted, !omitted.isEmpty else { return Array(ids.indices) }
        return ids.indices.filter { !omitted.contains(cell(at:$0)) }
    }

    func verifyCells() throws {
        guard let omitted, !omitted.isEmpty else { return }
        guard omitted.count < ids.count, omitted.isSubset(of:Set(ids.indices.map { cell(at:$0) })) else {
            throw CADFailure(reason:"阵列位置无效或已跳过所有副本，请至少保留一个副本。")
        }
    }

    // Members outside a resized array stop participating on commit. A point
    // restored inside the retained grid gets its original local identifier.
    func previousSlot(_ slot: Int,in old: LinePattern) -> Int? {
        guard mode == .grid, old.mode == .grid else { return slot }
        guard count > 0, (1...4096).contains(old.count) else { return nil }
        let row = slot/count, column = slot%count
        guard row < old.rows, column < old.count else { return nil }
        return row*old.count+column
    }
}
