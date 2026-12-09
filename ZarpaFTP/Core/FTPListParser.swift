import Foundation

/// Parsers de listados FTP: MLSD (RFC 3659), LIST estilo Unix y LIST estilo DOS/IIS.
enum FTPListParser {

    // MARK: MLSD

    static func parseMLSD(_ text: String, parent: String) -> [FileItem] {
        var items: [FileItem] = []
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            let line = String(rawLine)
            // "facts; nombre"  (el nombre va tras el primer "; ")
            guard let sep = line.range(of: "; ") ?? line.range(of: ";") else { continue }
            let factsPart = String(line[..<sep.lowerBound])
            let name = String(line[sep.upperBound...])
            guard !name.isEmpty, name != ".", name != ".." else { continue }

            var facts: [String: String] = [:]
            for fact in factsPart.split(separator: ";") {
                if let eq = fact.firstIndex(of: "=") {
                    let key = fact[..<eq].lowercased()
                    facts[String(key)] = String(fact[fact.index(after: eq)...])
                }
            }
            let type = (facts["type"] ?? "file").lowercased()
            if type == "cdir" || type == "pdir" { continue }

            let isDir = type == "dir"
            let isLink = type.hasPrefix("os.unix=slink") || type == "os.unix=symlink"
            let size = Int64(facts["size"] ?? facts["sizd"] ?? "") ?? 0
            let modified = facts["modify"].flatMap(parseMLSDTime)
            var perms: String? = nil
            if let unixMode = facts["unix.mode"], let mode = UInt32(unixMode, radix: 8) {
                perms = Format.permissionString(mode)
            }

            items.append(FileItem(name: name,
                                  path: RPath.join(parent, name),
                                  isDirectory: isDir,
                                  isSymlink: isLink,
                                  size: size,
                                  modified: modified,
                                  permissions: perms))
        }
        return items
    }

    static func parseMLSDTime(_ s: String) -> Date? {
        // YYYYMMDDHHMMSS[.sss]
        let base = String(s.prefix(14))
        guard base.count == 14 else { return nil }
        var comps = DateComponents()
        comps.timeZone = TimeZone(identifier: "UTC")
        comps.year = Int(base.prefix(4))
        comps.month = Int(base.dropFirst(4).prefix(2))
        comps.day = Int(base.dropFirst(6).prefix(2))
        comps.hour = Int(base.dropFirst(8).prefix(2))
        comps.minute = Int(base.dropFirst(10).prefix(2))
        comps.second = Int(base.dropFirst(12).prefix(2))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: comps)
    }

    // MARK: LIST (Unix y DOS)

    static func parseList(_ text: String, parent: String, now: Date = Date()) -> [FileItem] {
        var items: [FileItem] = []
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = String(rawLine)
            if line.hasPrefix("total ") || line.isEmpty { continue }
            if let item = parseUnixLine(line, parent: parent, now: now) ?? parseDOSLine(line, parent: parent) {
                if item.name == "." || item.name == ".." { continue }
                items.append(item)
            }
        }
        return items
    }

    private static let months = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
                                 "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]

    private static func parseUnixLine(_ line: String, parent: String, now: Date) -> FileItem? {
        // drwxr-xr-x 2 user group 4096 Jan  5 12:34 nombre con espacios
        guard let first = line.first, "-dlbcps".contains(first) else { return nil }
        let parts = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: true)
        guard parts.count >= 9 else { return nil }
        let perm = String(parts[0])
        guard perm.count >= 10 else { return nil }
        guard let size = Int64(parts[4]) else { return nil }
        guard let month = months[parts[5].lowercased()], let day = Int(parts[6]) else { return nil }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        var comps = DateComponents()
        comps.timeZone = TimeZone(identifier: "UTC")
        comps.month = month
        comps.day = day
        let timeOrYear = String(parts[7])
        if timeOrYear.contains(":") {
            let hm = timeOrYear.split(separator: ":")
            comps.hour = Int(hm.first ?? "0")
            comps.minute = Int(hm.last ?? "0")
            comps.year = cal.component(.year, from: now)
            if let d = cal.date(from: comps), d > now.addingTimeInterval(24 * 3600) {
                comps.year! -= 1   // fecha "futura": es del ano pasado
            }
        } else {
            comps.year = Int(timeOrYear)
        }
        let modified = cal.date(from: comps)

        var name = String(parts[8])
        let isLink = first == "l"
        if isLink, let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }

        return FileItem(name: name,
                        path: RPath.join(parent, name),
                        isDirectory: first == "d",
                        isSymlink: isLink,
                        size: size,
                        modified: modified,
                        permissions: String(perm.prefix(10).dropFirst()))
    }

    private static func parseDOSLine(_ line: String, parent: String) -> FileItem? {
        // 12-31-23  10:15PM       <DIR>          nombre
        // 12-31-23  10:15PM              12345 fichero.txt
        let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard parts.count >= 4 else { return nil }
        let datePart = String(parts[0]), timePart = String(parts[1]), sizeOrDir = String(parts[2])
        let name = String(parts[3])
        let dateBits = datePart.split(separator: "-")
        guard dateBits.count == 3, let m = Int(dateBits[0]), let d = Int(dateBits[1]), var y = Int(dateBits[2]) else { return nil }
        if y < 100 { y += y < 70 ? 2000 : 1900 }

        var hour = 0, minute = 0
        let upper = timePart.uppercased()
        let isPM = upper.hasSuffix("PM")
        let clean = upper.replacingOccurrences(of: "AM", with: "").replacingOccurrences(of: "PM", with: "")
        let hm = clean.split(separator: ":")
        if hm.count == 2, let h = Int(hm[0]), let mi = Int(hm[1]) {
            hour = h % 12 + (isPM ? 12 : 0)
            if !upper.hasSuffix("AM") && !upper.hasSuffix("PM") { hour = h }
            minute = mi
        }
        var comps = DateComponents()
        comps.timeZone = TimeZone(identifier: "UTC")
        comps.year = y; comps.month = m; comps.day = d; comps.hour = hour; comps.minute = minute
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!

        let isDir = sizeOrDir.uppercased() == "<DIR>"
        let size = isDir ? 0 : (Int64(sizeOrDir) ?? -1)
        if !isDir && size < 0 { return nil }
        return FileItem(name: name, path: RPath.join(parent, name), isDirectory: isDir,
                        size: size, modified: cal.date(from: comps))
    }
}
