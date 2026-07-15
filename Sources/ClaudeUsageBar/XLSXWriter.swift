import Foundation

/// Builds a minimal multi-sheet .xlsx (OOXML) file with no external packages.
///
/// We emit only the parts Excel requires and zip them with `ZipArchive`. Cells
/// are either inline strings (used for the date columns) or plain numbers (used
/// for the `% used` column). We deliberately omit `styles.xml`: dates are
/// pre-formatted into human-readable strings, so no number-format styling is
/// needed.
enum XLSXWriter {
    enum Cell {
        case text(String)
        case number(Double)
    }

    struct Sheet {
        let name: String
        let rows: [[Cell]]
    }

    /// Write the workbook to `url` atomically (temp file, then move into place).
    static func write(sheets: [Sheet], to url: URL) throws {
        var entries: [ZipArchive.Entry] = []

        entries.append(.init(name: "[Content_Types].xml", data: contentTypes(sheetCount: sheets.count)))
        entries.append(.init(name: "_rels/.rels", data: rootRels()))
        entries.append(.init(name: "xl/workbook.xml", data: workbook(sheets: sheets)))
        entries.append(.init(name: "xl/_rels/workbook.xml.rels", data: workbookRels(sheetCount: sheets.count)))
        for (i, sheet) in sheets.enumerated() {
            entries.append(.init(name: "xl/worksheets/sheet\(i + 1).xml", data: worksheet(sheet)))
        }

        let data = ZipArchive.archive(entries)

        let tmp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).tmp")
        try data.write(to: tmp, options: .atomic)
        _ = try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tmp, to: url)
    }

    // MARK: - Parts

    private static func contentTypes(sheetCount: Int) -> Data {
        var overrides = ""
        for i in 1...max(1, sheetCount) {
            overrides += "<Override PartName=\"/xl/worksheets/sheet\(i).xml\" "
                + "ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/xl/workbook.xml" \
        ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
        \(overrides)</Types>
        """
        return Data(xml.utf8)
    }

    private static func rootRels() -> Data {
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" \
        Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" \
        Target="xl/workbook.xml"/></Relationships>
        """
        return Data(xml.utf8)
    }

    private static func workbook(sheets: [Sheet]) -> Data {
        var sheetTags = ""
        for (i, sheet) in sheets.enumerated() {
            sheetTags += "<sheet name=\"\(escape(sheet.name))\" sheetId=\"\(i + 1)\" r:id=\"rId\(i + 1)\"/>"
        }
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
        <sheets>\(sheetTags)</sheets></workbook>
        """
        return Data(xml.utf8)
    }

    private static func workbookRels(sheetCount: Int) -> Data {
        var rels = ""
        for i in 1...max(1, sheetCount) {
            rels += "<Relationship Id=\"rId\(i)\" "
                + "Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" "
                + "Target=\"worksheets/sheet\(i).xml\"/>"
        }
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(rels)</Relationships>
        """
        return Data(xml.utf8)
    }

    private static func worksheet(_ sheet: Sheet) -> Data {
        var rowsXML = ""
        for (r, row) in sheet.rows.enumerated() {
            let rowNum = r + 1
            var cellsXML = ""
            for (c, cell) in row.enumerated() {
                let ref = "\(columnName(c))\(rowNum)"
                switch cell {
                case .text(let s):
                    cellsXML += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(s))</t></is></c>"
                case .number(let n):
                    cellsXML += "<c r=\"\(ref)\"><v>\(formatNumber(n))</v></c>"
                }
            }
            rowsXML += "<row r=\"\(rowNum)\">\(cellsXML)</row>"
        }
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <sheetData>\(rowsXML)</sheetData></worksheet>
        """
        return Data(xml.utf8)
    }

    // MARK: - Helpers

    /// Spreadsheet column name for a zero-based index (0 -> A, 26 -> AA).
    private static func columnName(_ index: Int) -> String {
        var n = index
        var name = ""
        repeat {
            name = String(UnicodeScalar(UInt8(65 + n % 26))) + name
            n = n / 26 - 1
        } while n >= 0
        return name
    }

    private static func formatNumber(_ n: Double) -> String {
        if n == n.rounded() { return String(Int(n)) }
        return String(n)
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
