import Foundation
import Compression

/// Just enough ZIP for .xlsx: write files uncompressed, read files stored or deflated.
enum Zip {
    static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 { var c = UInt32(i); for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }; table[i] = c }
        var crc: UInt32 = 0xFFFFFFFF
        for b in data { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }

    private static func le16(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8((v >> 8) & 255)] }
    private static func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * UInt32($0))) & 255) } }

    static func write(_ files: [(name: String, data: Data)]) -> Data {
        var out = Data(), central = Data()
        for f in files {
            let name = Data(f.name.utf8), crc = crc32(f.data), offset = out.count
            var local = Data([0x50, 0x4B, 0x03, 0x04]); local += le16(20) + le16(0) + le16(0) + le16(0) + le16(0x21)
            local += le32(crc) + le32(UInt32(f.data.count)) + le32(UInt32(f.data.count)) + le16(name.count) + le16(0)
            out += local + name + f.data
            var c = Data([0x50, 0x4B, 0x01, 0x02]); c += le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0x21)
            c += le32(crc) + le32(UInt32(f.data.count)) + le32(UInt32(f.data.count)) + le16(name.count) + le16(0) + le16(0)
            c += le16(0) + le16(0) + le32(0) + le32(UInt32(offset))
            central += c + name
        }
        let start = out.count
        out += central
        var end = Data([0x50, 0x4B, 0x05, 0x06]); end += le16(0) + le16(0) + le16(files.count) + le16(files.count)
        end += le32(UInt32(central.count)) + le32(UInt32(start)) + le16(0)
        return out + end
    }

    /// All entries of a ZIP by name. Entries it cannot read are left out.
    static func read(_ zip: Data) -> [String: Data] {
        let b = [UInt8](zip)
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard b.count > 22 else { return [:] }
        var e = b.count - 22
        while e >= 0, !(b[e] == 0x50 && b[e + 1] == 0x4B && b[e + 2] == 5 && b[e + 3] == 6) { e -= 1 }
        guard e >= 0 else { return [:] }
        var p = u32(e + 16), out: [String: Data] = [:]
        for _ in 0..<u16(e + 10) {
            guard p + 46 <= b.count, u32(p) == 0x02014B50 else { break }
            let method = u16(p + 10), csize = u32(p + 20), nlen = u16(p + 28), xlen = u16(p + 30), clen = u16(p + 32), lo = u32(p + 42)
            let name = String(decoding: b[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            p += 46 + nlen + xlen + clen
            guard lo + 30 <= b.count else { continue }
            let ds = lo + 30 + u16(lo + 26) + u16(lo + 28)
            guard ds + csize <= b.count else { continue }
            let raw = Data(b[ds..<(ds + csize)])
            if method == 0 { out[name] = raw }
            else if method == 8, let d = try? (raw as NSData).decompressed(using: .zlib) as Data { out[name] = d }   // raw deflate
        }
        return out
    }
}

/// A table written as CSV (semicolon-free, comma separated) or a minimal .xlsx.
enum TableExport {
    static func csv(_ header: [String], _ rows: [[String]]) -> String {
        func q(_ s: String) -> String { s.contains(where: { ",\"\n".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        return ([header] + rows).map { $0.map(q).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    static func tsv(_ header: [String], _ rows: [[String]]) -> String { ([header] + rows).map { $0.joined(separator: "\t") }.joined(separator: "\n") }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
    private static func col(_ i: Int) -> String { i < 26 ? String(UnicodeScalar(65 + i)!) : col(i / 26 - 1) + String(UnicodeScalar(65 + i % 26)!) }

    static func xlsx(_ header: [String], _ rows: [[String]]) -> Data {
        func cell(_ s: String, _ r: Int, _ c: Int) -> String {
            let ref = "\(col(c))\(r)"
            if !s.isEmpty, let v = Double(s) { return "<c r=\"\(ref)\"><v>\(v)</v></c>" }
            return "<c r=\"\(ref)\" t=\"inlineStr\"><is><t>\(esc(s))</t></is></c>"
        }
        let all = [header] + rows
        let sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
            + all.enumerated().map { r, row in "<row r=\"\(r + 1)\">" + row.enumerated().map { cell($1, r + 1, $0) }.joined() + "</row>" }.joined()
            + "</sheetData></worksheet>"
        let files: [(String, String)] = [
            ("[Content_Types].xml", "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"),
            ("_rels/.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"),
            ("xl/workbook.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Prices\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"),
            ("xl/_rels/workbook.xml.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>"),
            ("xl/worksheets/sheet1.xml", sheet),
        ]
        return Zip.write(files.map { ($0.0, Data($0.1.utf8)) })
    }
}
