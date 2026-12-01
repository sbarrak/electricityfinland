import Foundation

/// Reads consumption exports: Excel (.xlsx, first sheet) or CSV with `;` `,` or tab, as the web app does (web/consumption.js).
/// Returns kWh per reading, keyed by the start time of the reading (Unix seconds). Several metering points are added up.
enum ConsumptionImport {
    enum Failure: LocalizedError {
        case unreadable, noTime, noValues
        var errorDescription: String? {
            switch self {
            case .unreadable: return "The file could not be read. Use .xlsx or CSV (an old .xls must be saved as .xlsx or CSV first)."
            case .noTime: return "No column with times was found."
            case .noValues: return "No consumption values were found."
            }
        }
    }

    static func parse(_ data: Data, fileName: String) throws -> [Int: Double] {
        let rows: [[String]]
        if data.starts(with: [0x50, 0x4B]) { rows = try xlsxRows(data) }
        else if data.starts(with: [0xD0, 0xCF]) { throw Failure.unreadable }   // old binary .xls
        else {
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw Failure.unreadable }
            rows = csvRows(text)
        }
        return try table(rows)
    }

    // MARK: CSV
    static func csvRows(_ text: String) -> [[String]] {
        let clean = text.replacingOccurrences(of: "\u{FEFF}", with: "")
        let lines = clean.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = lines.first else { return [] }
        let delim = [";", "\t", ","].max { first.components(separatedBy: String($0)).count < first.components(separatedBy: String($1)).count } ?? ";"
        return lines.map { split($0, Character(delim)) }
    }
    private static func split(_ line: String, _ d: Character) -> [String] {
        var out: [String] = [], cur = "", q = false
        for ch in line {
            if ch == "\"" { q.toggle() } else if ch == d && !q { out.append(cur); cur = "" } else { cur.append(ch) }
        }
        out.append(cur)
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    // MARK: XLSX
    static func xlsxRows(_ data: Data) throws -> [[String]] {
        let files = Zip.read(data)
        guard let sheetName = files.keys.filter({ $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }).sorted().first,
              let sheet = files[sheetName] else { throw Failure.unreadable }
        var shared: [String] = []
        if let s = files["xl/sharedStrings.xml"] { let p = SharedStringsParser(); p.run(s); shared = p.strings }
        let p = SheetParser(shared: shared); p.run(sheet)
        return p.rows
    }

    private final class SharedStringsParser: NSObject, XMLParserDelegate {
        var strings: [String] = []; private var cur = ""; private var inT = false; private var inSI = false
        func run(_ d: Data) { let x = XMLParser(data: d); x.delegate = self; x.parse() }
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if e == "si" { inSI = true; cur = "" } else if e == "t" { inT = true }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if inT && inSI { cur += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == "t" { inT = false } else if e == "si" { strings.append(cur); inSI = false }
        }
    }

    private final class SheetParser: NSObject, XMLParserDelegate {
        let shared: [String]; var rows: [[String]] = []
        private var row: [String] = []; private var ref = ""; private var type = ""; private var text = ""; private var inV = false; private var inT = false
        init(shared: [String]) { self.shared = shared }
        func run(_ d: Data) { let x = XMLParser(data: d); x.delegate = self; x.parse() }
        static func column(_ ref: String) -> Int {
            var n = 0; for ch in ref.uppercased() { guard let a = ch.asciiValue, a >= 65, a <= 90 else { break }; n = n * 26 + Int(a - 64) }
            return max(n - 1, 0)
        }
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            switch e {
            case "row": row = []
            case "c": ref = a["r"] ?? ""; type = a["t"] ?? ""; text = ""
            case "v": inV = true
            case "t": inT = true
            default: break
            }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if inV || inT { text += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            switch e {
            case "v": inV = false
            case "t": inT = false
            case "c":
                let col = Self.column(ref)
                while row.count < col { row.append("") }
                row.append(type == "s" ? (Int(text).flatMap { $0 < shared.count ? shared[$0] : nil } ?? "") : text)
            case "row": rows.append(row)
            default: break
            }
        }
    }

    // MARK: table → readings
    private static let fin: DateFormatter = {
        let f = DateFormatter(); f.timeZone = Finland.tz; f.locale = Locale(identifier: "en_US_POSIX"); return f
    }()
    private static let isoParsers: [ISO8601DateFormatter] = {
        let a = ISO8601DateFormatter(), b = ISO8601DateFormatter(); b.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [a, b]
    }()

    static func parseTime(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        for p in isoParsers { if let d = p.date(from: t) { return d } }
        for f in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "d.M.yyyy H:mm:ss", "d.M.yyyy H:mm", "d.M.yyyy", "yyyy-MM-dd", "d/M/yyyy H:mm", "d/M/yyyy"] {
            fin.dateFormat = f
            if let d = fin.date(from: t) { return d }
        }
        if let n = Double(t.replacingOccurrences(of: ",", with: ".")), n > 20000, n < 80000 {   // Excel serial date
            let secs = (n - 25569) * 86400
            return Date(timeIntervalSince1970: (secs / 900).rounded() * 900 - Double(Finland.tz.secondsFromGMT(for: Date(timeIntervalSince1970: secs))))
        }
        return nil
    }

    static func number(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: " ", with: "")
        guard !t.isEmpty else { return nil }
        return Double(t.replacingOccurrences(of: ",", with: "."))
    }

    static func table(_ rows: [[String]]) throws -> [Int: Double] {
        let hIdx = rows.firstIndex { r in r.contains { !$0.isEmpty && number($0) == nil && parseTime($0) == nil } } ?? -1
        let header = hIdx >= 0 ? rows[hIdx].map { $0.lowercased() } : []
        let data = Array(rows.dropFirst(hIdx + 1)).filter { !$0.isEmpty }
        guard !data.isEmpty else { throw Failure.noValues }
        let width = data.map(\.count).max() ?? 0
        func colVals(_ c: Int) -> [String] { data.map { c < $0.count ? $0[c] : "" } }
        // time column: first one whose cells mostly parse as a time (not a plain small number)
        let timeCol = (0..<width).first { c in
            let v = colVals(c).filter { !$0.isEmpty }; guard !v.isEmpty else { return false }
            let ok = v.prefix(30).filter { parseTime($0) != nil && !(Double($0) != nil && Double($0)! < 20000) }.count
            return Double(ok) >= Double(min(v.count, 30)) * 0.8 && !(c < header.count && (header[c].contains("end") || header[c].contains("loppu")))
        }
        guard let tc = timeCol else { throw Failure.noTime }
        // separate hour column right after a date-only column
        let hourCol: Int? = (tc + 1 < width && (tc + 1 < header.count ? ["tunti", "hour", "klo"].contains { header[tc + 1].contains($0) } : false)) ? tc + 1 : nil
        let isProduction: (Int) -> Bool = { c in c < header.count && ["tuotanto", "production", "generation", "myyty"].contains { header[c].contains($0) } }
        let typeCol = (0..<width).first { c in c < header.count && (header[c].contains("product type") || header[c].contains("tuotetyyppi")) }
        let numeric = (0..<width).filter { c in
            c != tc && c != hourCol && !isProduction(c) && colVals(c).prefix(30).filter({ number($0) != nil }).count > min(colVals(c).count, 30) / 2
        }
        func score(_ c: Int) -> Int {
            guard c < header.count else { return 0 }
            let h = header[c]
            return (["kulutus", "consum", "kwh", "wh", "energy", "quantity", "määrä"].contains { h.contains($0) } ? 2 : 0)
                - (["hinta", "price", "temp", "lämpö", "kustann", "cost", "gsrn", "metering", "mittaus", "resolution"].contains { h.contains($0) } ? 3 : 0)
        }
        guard let vc = numeric.max(by: { score($0) < score($1) }) else { throw Failure.noValues }
        let h = vc < header.count ? header[vc] : (header.first { $0.contains("unit") || $0.contains("yksikkö") } ?? "")
        let unitCol = (0..<width).first { c in c < header.count && (header[c].contains("unit") || header[c].contains("yksikkö")) }
        var factor = 1.0
        func unitFactor(_ u: String) -> Double? {
            let x = u.lowercased().replacingOccurrences(of: " ", with: "")
            if x.contains("mwh") { return 1000 }; if x.contains("kwh") { return 1 }; if x == "wh" || x.hasSuffix("(wh)") || x.contains("[wh]") { return 0.001 }
            return nil
        }
        factor = unitFactor(h) ?? unitCol.flatMap { c in data.first.flatMap { c < $0.count ? unitFactor($0[c]) : nil } } ?? 1
        var out: [Int: Double] = [:]
        for r in data {
            if let t = typeCol, t < r.count, ["production", "tuotanto", "8716867000020"].contains(where: { r[t].lowercased().contains($0) }) { continue }
            guard tc < r.count, var d = parseTime(r[tc]), vc < r.count, let v = number(r[vc]) else { continue }
            if let hc = hourCol, hc < r.count, let hh = number(r[hc]) {
                let cal = Finland.calendar
                d = cal.date(byAdding: .hour, value: Int(hh), to: cal.startOfDay(for: d)) ?? d
            }
            out[Int(d.timeIntervalSince1970), default: 0] += v * factor
        }
        guard !out.isEmpty else { throw Failure.noValues }
        return out
    }
}

extension PriceStore {
    func importConsumption(_ readings: [Int: Double]) {
        snap.consumption.merge(readings) { $1 }   // importing the same period again replaces it
        applySnapshot(); save()
    }
    func clearConsumption() { snap.consumption = [:]; applySnapshot(); save() }
}
