import Foundation

struct DiffLine: Identifiable {
    enum Kind { case same, added, removed }
    let id = UUID()
    let kind: Kind
    let text: String
}

enum TextDiff {
    /// Diferencias por líneas entre `old` (servidor) y `new` (tu copia). nil si es demasiado grande.
    static func lines(old: String, new: String) -> [DiffLine]? {
        let a = old.components(separatedBy: "\n")
        let b = new.components(separatedBy: "\n")
        var start = 0
        while start < a.count, start < b.count, a[start] == b[start] { start += 1 }
        var endA = a.count, endB = b.count
        while endA > start, endB > start, a[endA - 1] == b[endB - 1] { endA -= 1; endB -= 1 }
        let ma = Array(a[start..<endA]), mb = Array(b[start..<endB])
        guard ma.count <= 2500, mb.count <= 2500 else { return nil }

        // LCS por programación dinámica sobre el tramo que cambia
        let n = ma.count, m = mb.count
        var table = [[Int32]](repeating: [Int32](repeating: 0, count: m + 1), count: n + 1)
        if n > 0, m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    table[i][j] = ma[i] == mb[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
                }
            }
        }
        var out: [DiffLine] = a[0..<start].map { DiffLine(kind: .same, text: $0) }
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, ma[i] == mb[j] { out.append(DiffLine(kind: .same, text: ma[i])); i += 1; j += 1 }
            else if j < m, i == n || table[i][j + 1] >= table[i + 1][j] { out.append(DiffLine(kind: .added, text: mb[j])); j += 1 }
            else { out.append(DiffLine(kind: .removed, text: ma[i])); i += 1 }
        }
        out += a[endA...].map { DiffLine(kind: .same, text: $0) }
        return out
    }
}
