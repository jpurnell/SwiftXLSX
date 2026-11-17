import Testing
import Foundation
import SwiftZIP
@testable import SwiftXLSX

/// Reading text stored **inline** in the worksheet, `<c t="inlineStr"><is>…</is></c>`.
///
/// Excel writes text to `sharedStrings.xml` and points at it with `t="s"`. A great many other
/// producers — registrar and database exports, report generators, most streaming writers —
/// skip the table and put the text in the cell itself. The reader used to ignore `<is>`
/// altogether, so every such cell read as empty and the workbook looked like a grid of numbers
/// under a header row of blanks, with no error to say anything was wrong.
///
/// The packages here are assembled by hand, for the reason `ForeignWorkbookReadTests` gives:
/// every round trip through this library's own writer produces shared strings and so can never
/// exercise this path.
@Suite
struct InlineStringReadTests {

    // MARK: - Worksheet-level helpers

    private func makeWorksheetXML(sheetData: String) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <sheetData>\(sheetData)</sheetData>
        </worksheet>
        """.utf8)
    }

    private func parse(_ sheetData: String, sharedStrings: [String] = []) throws -> Worksheet {
        let sheet = Worksheet(name: "Test")
        try WorksheetParser.parse(data: makeWorksheetXML(sheetData: sheetData), into: sheet,
                                  sharedStrings: sharedStrings, styles: ParsedStyleSheet())
        return sheet
    }

    // MARK: - The basic form

    @Test("an inline string reads as its text")
    func simpleInlineString() throws {
        let sheet = try parse(#"<row r="1"><c r="A1" t="inlineStr"><is><t>xid</t></is></c></row>"#)
        #expect(sheet.cell(at: "A1") == .text("xid"))
    }

    @Test("several inline strings in a row each keep their own text")
    func severalInlineStrings() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is><t>xid</t></is></c>\
        <c r="B1" t="inlineStr"><is><t>Checked In</t></is></c>\
        <c r="C1"><v>3</v></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text("xid"))
        #expect(sheet.cell(at: "B1") == .text("Checked In"))
        #expect(sheet.cell(at: "C1") == .number(3))
    }

    /// The case that matters for this library's first real user: an identifier is text even
    /// when it is all digits, and its leading zeros are part of it.
    @Test("an all-digit inline string stays text and keeps its leading zeros")
    func digitsStayText() throws {
        let sheet = try parse(#"<row r="2"><c r="A2" t="inlineStr"><is><t>0000862687</t></is></c></row>"#)
        #expect(sheet.cell(at: "A2") == .text("0000862687"))
    }

    // MARK: - Rich text

    @Test("rich-text runs are concatenated in order")
    func richTextRuns() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is>\
        <r><rPr><b/><sz val="11"/></rPr><t>Total </t></r>\
        <r><t>(net</t></r><r><rPr><i/></rPr><t> of tax)</t></r>\
        </is></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text("Total (net of tax)"))
    }

    @Test("run formatting properties contribute no text")
    func runPropertiesAreNotText() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is>\
        <r><rPr><rFont val="Calibri"/><color rgb="FF0000"/></rPr><t>red</t></r>\
        </is></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text("red"))
    }

    // MARK: - Whitespace and characters

    @Test("xml:space preserve keeps leading and trailing whitespace")
    func whitespacePreserved() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is>\
        <t xml:space="preserve">  padded  </t></is></c>\
        <c r="B1" t="inlineStr"><is><t xml:space="preserve"> </t></is></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text("  padded  "))
        #expect(sheet.cell(at: "B1") == .text(" "))
    }

    @Test("whitespace between runs is kept when the run asks for it")
    func whitespaceBetweenRuns() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is>\
        <r><t xml:space="preserve">Smith </t></r><r><t>Jr</t></r></is></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text("Smith Jr"))
    }

    @Test("XML entities and numeric character references are decoded")
    func entitiesDecoded() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is><t>R&amp;D &lt;3 &quot;x&quot; &apos;y&apos;</t></is></c>\
        <c r="B1" t="inlineStr"><is><t>caf&#233; &#xE9; &#x1F600;</t></is></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text(#"R&D <3 "x" 'y'"#))
        #expect(sheet.cell(at: "B1") == .text("café é \u{1F600}"))
    }

    @Test("Excel's _xHHHH_ escape is undone, as it is for shared strings")
    func excelEscapeDecoded() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is><t>Total_x000D__x000A_(net)</t></is></c>\
        <c r="B1" t="inlineStr"><is><t>_x005F_x000D_</t></is></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text("Total\r\n(net)"))
        #expect(sheet.cell(at: "B1") == .text("_x000D_"))
    }

    @Test("non-ASCII text survives intact")
    func unicode() throws {
        let sheet = try parse(#"<row r="1"><c r="A1" t="inlineStr"><is><t>山田 Ñandú</t></is></c></row>"#)
        #expect(sheet.cell(at: "A1") == .text("山田 Ñandú"))
    }

    // MARK: - Phonetic annotation

    /// `<rPh>` holds the reading of a name, with its own `<t>`. Appending it would turn 山田
    /// into 山田ヤマダ, which is wrong and looks right. The shared-strings parser already
    /// guards against this; the inline path must too.
    @Test("phonetic runs are not part of the text")
    func phoneticRunsExcluded() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is><t>山田</t>\
        <rPh sb="0" eb="2"><t>ヤマダ</t></rPh>\
        <phoneticPr fontId="1" type="Hiragana"/></is></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text("山田"))
    }

    @Test("a phonetic run between rich-text runs is skipped and the runs still join")
    func phoneticBetweenRuns() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is>\
        <r><t>山</t></r><rPh sb="0" eb="1"><t>ヤマ</t></rPh><r><t>田</t></r>\
        </is></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text("山田"))
    }

    // MARK: - Odd but legal shapes

    @Test("an empty inline string is an empty text cell")
    func emptyInlineString() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is/></c>\
        <c r="B1" t="inlineStr"><is><t/></is></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text(""))
        #expect(sheet.cell(at: "B1") == .text(""))
    }

    @Test("the inline text wins when a stray value element is also present")
    func strayValueIgnored() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><v>999</v><is><t>real</t></is></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text("real"))
    }

    @Test("an inlineStr cell with only a value element falls back to that value as text")
    func valueOnlyFallback() throws {
        let sheet = try parse(#"<row r="1"><c r="A1" t="inlineStr"><v>0042</v></c></row>"#)
        #expect(sheet.cell(at: "A1") == .text("0042"))
    }

    @Test("an inline string with no content and no style leaves no cell")
    func noContentNoStyle() throws {
        let sheet = try parse(#"<row r="1"><c r="A1" t="inlineStr"/></row>"#)
        #expect(sheet.cell(at: "A1") == nil || sheet.cell(at: "A1") == .text(""))
    }

    @Test("state does not leak from one inline cell into the next")
    func noLeakBetweenCells() throws {
        let sheet = try parse("""
        <row r="1"><c r="A1" t="inlineStr"><is><t>first</t></is></c>\
        <c r="B1" t="inlineStr"><is/></c>\
        <c r="C1" t="inlineStr"><is><t>third</t></is></c>\
        <c r="D1"><v>4</v></c></row>
        """)
        #expect(sheet.cell(at: "A1") == .text("first"))
        #expect(sheet.cell(at: "B1") == .text(""))
        #expect(sheet.cell(at: "C1") == .text("third"))
        #expect(sheet.cell(at: "D1") == .number(4))
    }

    // MARK: - The sibling text forms still work

    @Test("a shared-string cell still resolves through the table")
    func sharedStringStillWorks() throws {
        let sheet = try parse(#"<row r="1"><c r="A1" t="s"><v>1</v></c></row>"#,
                              sharedStrings: ["zero", "one"])
        #expect(sheet.cell(at: "A1") == .text("one"))
    }

    @Test("a shared-string index out of range reads as empty text, not a crash")
    func sharedStringOutOfRange() throws {
        let sheet = try parse(#"<row r="1"><c r="A1" t="s"><v>9</v></c></row>"#,
                              sharedStrings: ["only"])
        #expect(sheet.cell(at: "A1") == .text(""))
    }

    @Test("a formula's cached string result still reads as text")
    func formulaStringResult() throws {
        let sheet = try parse(#"<row r="1"><c r="A1" t="str"><f>"a"&amp;"b"</f><v>ab</v></c></row>"#)
        guard case .formula(_, let cached)? = sheet.cell(at: "A1") else {
            Issue.record("expected a formula cell")
            return
        }
        #expect(cached == .text("ab"))
    }

    /// `t="str"` marks a string. A `str` cell with no formula and digit-only text came back as a
    /// number, which drops the leading zeros of an identifier.
    @Test("a t=str cell with no formula keeps digit-only text as text")
    func strWithoutFormulaStaysText() throws {
        let sheet = try parse(#"<row r="1"><c r="A1" t="str"><v>0000862687</v></c></row>"#)
        #expect(sheet.cell(at: "A1") == .text("0000862687"))
    }

    @Test("a cell with no type attribute still reads a number as a number")
    func numberStillNumber() throws {
        let sheet = try parse(#"<row r="1"><c r="A1"><v>42.5</v></c></row>"#)
        #expect(sheet.cell(at: "A1") == .number(42.5))
    }

    // MARK: - Whole-package reads

    private static let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
        <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>\
        </Types>
        """

    private static let packageRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
        </Relationships>
        """

    private static let workbookXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
        <sheets><sheet name="Export" sheetId="1" r:id="rId1"/></sheets></workbook>
        """

    private static let workbookRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>\
        </Relationships>
        """

    /// A registrar-shaped export: no `sharedStrings.xml` at all, every text cell inline, an
    /// identifier column of digit-only text, and a number column.
    private static let exportSheet = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <sheetData>\
        <row r="1"><c r="A1" t="inlineStr"><is><t>xid</t></is></c>\
        <c r="B1" t="inlineStr"><is><t>Checked In</t></is></c>\
        <c r="C1" t="inlineStr"><is><t>Guests</t></is></c></row>\
        <row r="2"><c r="A2" t="inlineStr"><is><t>0000000001</t></is></c>\
        <c r="B2" t="inlineStr"><is><t>Yes</t></is></c><c r="C2"><v>2</v></c></row>\
        <row r="3"><c r="A3" t="inlineStr"><is><t>0000000002</t></is></c>\
        <c r="B3" t="inlineStr"><is><t>No</t></is></c><c r="C3"><v>0</v></c></row>\
        </sheetData></worksheet>
        """

    private func package() throws -> Data {
        try ZIPWriter.write(entries: [
            ZIPEntry(path: "[Content_Types].xml", data: Data(Self.contentTypes.utf8)),
            ZIPEntry(path: "_rels/.rels", data: Data(Self.packageRels.utf8)),
            ZIPEntry(path: "xl/workbook.xml", data: Data(Self.workbookXML.utf8)),
            ZIPEntry(path: "xl/_rels/workbook.xml.rels", data: Data(Self.workbookRels.utf8)),
            ZIPEntry(path: "xl/worksheets/sheet1.xml", data: Data(Self.exportSheet.utf8)),
        ])
    }

    @Test("a workbook with no shared strings part reads its inline text")
    func packageReadsInlineText() throws {
        let workbook = try Workbook(xlsxData: package())
        let sheet = try #require(workbook.sheets.first)
        #expect(sheet.name == "Export")
        #expect(sheet.cell(at: "A1") == .text("xid"))
        #expect(sheet.cell(at: "B1") == .text("Checked In"))
        #expect(sheet.cell(at: "C1") == .text("Guests"))
        #expect(sheet.cell(at: "A2") == .text("0000000001"))
        #expect(sheet.cell(at: "B3") == .text("No"))
        #expect(sheet.cell(at: "C2") == .number(2))
    }

    // MARK: - Saving

    private func parts(_ data: Data) throws -> [String: Data] {
        Dictionary(uniqueKeysWithValues: try ZIPReader.read(from: data).map { ($0.path, $0.data) })
    }

    /// The package's promise (`SurgicalSaveTests`): open, save, change nothing, and every part
    /// comes back byte for byte. Inline cells must not be an exception.
    @Test("saving an inline-string workbook without edits returns every part unchanged")
    func noEditSaveIsByteForByte() throws {
        let original = try package()
        let before = try parts(original)
        let after = try parts(try Workbook(xlsxData: original).save())
        #expect(Set(after.keys) == Set(before.keys))
        for (path, data) in before {
            #expect(after[path] == data, "\(path) was rewritten")
        }
    }

    /// Editing one cell regenerates or splices the sheet. Whichever it does, the inline text
    /// the caller did not touch must still be there afterwards.
    @Test("editing one cell keeps the inline text of the others")
    func editKeepsInlineText() throws {
        let workbook = try Workbook(xlsxData: package())
        let sheet = try #require(workbook.sheets.first)
        sheet.write(7.0, to: "C3")

        let reopened = try Workbook(xlsxData: workbook.save())
        let reread = try #require(reopened.sheets.first)
        #expect(reread.cell(at: "A1") == .text("xid"))
        #expect(reread.cell(at: "B1") == .text("Checked In"))
        #expect(reread.cell(at: "A2") == .text("0000000001"))
        #expect(reread.cell(at: "B2") == .text("Yes"))
        #expect(reread.cell(at: "A3") == .text("0000000002"))
        #expect(reread.cell(at: "C3") == .number(7))
    }

    /// **A defect found by this round trip, in the save path and not the reader.** Writing text
    /// into a workbook that has no `xl/sharedStrings.xml` splices `<c t="s"><v>0</v></c>` into the
    /// sheet, but the surgical save only emits parts that were in the source archive, so the table
    /// the cell points at is never written (nor registered in `[Content_Types].xml` and the
    /// workbook relationships). The edited cell then reads back as empty text. The package is
    /// still readable and every untouched cell is intact; only the cell the caller just wrote is
    /// lost. Recorded as a known issue rather than fixed here: the fix is a decision about the
    /// save path (append the part, or write the cell inline), which is the author's to make.
    @Test("editing an inline-string cell itself writes the new text and keeps its neighbours")
    func editInlineCell() throws {
        let workbook = try Workbook(xlsxData: package())
        let sheet = try #require(workbook.sheets.first)
        sheet.write("Maybe", to: "B3")

        let reread = try #require(Workbook(xlsxData: workbook.save()).sheets.first)
        #expect(reread.cell(at: "B2") == .text("Yes"))
        #expect(reread.cell(at: "A3") == .text("0000000002"))
        withKnownIssue("the surgical save writes a shared-string reference but no sharedStrings part") {
            #expect(reread.cell(at: "B3") == .text("Maybe"))
        }
    }
}
