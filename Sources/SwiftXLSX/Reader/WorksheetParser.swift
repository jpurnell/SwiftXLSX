import Foundation
import SwiftExcelCore

/// Parses an OOXML worksheet (`xl/worksheets/sheetN.xml`) into a ``Worksheet``.
///
/// Handles cell values (number, text via shared strings, boolean, error, formula),
/// layout features (freeze panes, column widths, row heights, auto-filter,
/// merged cells), and data validations (list, decimal, integer).
final class WorksheetParser: NSObject, XMLParserDelegate {
    private weak var sheet: Worksheet?
    private let sharedStrings: [String]
    private let phonetics: [String?]
    private let styles: ParsedStyleSheet

    // MARK: - Cell parsing state

    private var currentCellRef = ""
    private var currentCellType: String?
    private var currentCellStyleIndex = 0
    private var currentValue = ""
    private var currentFormula = ""
    private var inValue = false
    private var inFormula = false
    private var inCell = false

    // MARK: - Inline string state

    /// The text of the current cell's `<is>` element, runs concatenated in order.
    private var currentInlineText = ""
    /// Whether the current cell carried an `<is>` element at all, so an empty one
    /// (`<is/>`) can be told from no inline text.
    private var sawInlineString = false
    private var inInlineString = false
    private var inInlineText = false
    /// Inside `<rPh>`, whose own `<t>` is how to say the text and not part of it.
    private var inInlinePhonetic = false

    // MARK: - Shared formula state

    /// A shared formula's text lives only on its group's master cell, keyed by `si`.
    private var sharedFormulaMasters: [Int: (origin: CellRef, ast: FormulaAST)] = [:]

    /// Group members met before their master. Resolved once the document ends.
    private var pendingSharedCells: [(reference: String, index: Int,
                                      cached: CellValue?, style: CellStyle)] = []

    private var currentFormulaType: String?
    private var currentSharedIndex: Int?

    /// A data table's span and input cells, from the `<f t="dataTable">` attributes.
    private var currentDataTable: (span: String, inputs: [CellRef])?

    /// The array-formula spans seen so far, each with the cell that carries the
    /// formula and the span as written.
    ///
    /// A legacy array formula is stored once, at its top-left cell, with a `ref`
    /// naming the rectangle it fills. The other cells in that rectangle carry an
    /// empty `<f/>` and their cached value, so they are only recognizable as
    /// computed by looking them up here. Excel writes cells in reading order and
    /// the anchor is the top-left, so a span is always recorded before its members
    /// are reached.
    private var arrayFormulaSpans: [(anchor: CellRef, span: String, range: CellRange)] = []

    // MARK: - Row state

    private var currentRow = 0

    // MARK: - Data validation state

    private var currentValidationSqref = ""
    private var currentValidationType = ""
    private var currentValidationFormula1 = ""
    private var currentValidationFormula2 = ""
    private var inFormula1 = false
    private var inFormula2 = false
    private var inDataValidation = false

    // MARK: - Public API

    /// Parses worksheet XML data, populating the given ``Worksheet``.
    ///
    /// - Parameters:
    ///   - data: The raw XML data for this worksheet.
    ///   - sheet: The worksheet to populate.
    ///   - sharedStrings: The shared strings table for resolving text cells.
    ///   - styles: The parsed style sheet for resolving cell styles.
    static func parse(data: Data, into sheet: Worksheet,
                      sharedStrings: [String], styles: ParsedStyleSheet,
                      phonetics: [String?] = []) throws {
        let handler = WorksheetParser(sheet: sheet, sharedStrings: sharedStrings,
                                      styles: styles, phonetics: phonetics)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = handler
        guard parser.parse() else {
            throw XLSXReadError.xmlParseError(
                part: "worksheet",
                description: parser.parserError?.localizedDescription ?? "Unknown error")
        }
    }

    private init(sheet: Worksheet, sharedStrings: [String], styles: ParsedStyleSheet,
                 phonetics: [String?] = []) {
        self.phonetics = phonetics
        self.sheet = sheet
        self.sharedStrings = sharedStrings
        self.styles = styles
    }

    // MARK: - XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        switch elementName {

        // Freeze panes
        case "pane":
            if attributeDict["state"] == "frozen",
               let topLeft = attributeDict["topLeftCell"] {
                sheet?.freezePanes(at: topLeft)
            }

        // Column widths
        case "col":
            if let minStr = attributeDict["min"], let min = Int(minStr),
               let maxStr = attributeDict["max"], let max = Int(maxStr),
               let widthStr = attributeDict["width"], let width = Double(widthStr) {
                for col in min...max {
                    sheet?.setColumnWidth(columnIndex: col, width: width)
                }
            }

        // Row
        case "row":
            if let rStr = attributeDict["r"], let row = Int(rStr) {
                currentRow = row
                if let htStr = attributeDict["ht"], let height = Double(htStr) {
                    sheet?.setRowHeight(row: row, height: height)
                }
            }

        // Cell
        case "c":
            inCell = true
            currentCellRef = attributeDict["r"] ?? ""
            currentCellType = attributeDict["t"]
            currentCellStyleIndex = Int(attributeDict["s"] ?? "0") ?? 0
            currentValue = ""
            currentFormula = ""
            currentFormulaType = nil
            currentSharedIndex = nil
            currentDataTable = nil
            currentInlineText = ""
            sawInlineString = false
            inInlineString = false
            inInlineText = false
            inInlinePhonetic = false

        // Inline string: `<c t="inlineStr"><is>…</is></c>`
        case "is" where inCell:
            inInlineString = true
            sawInlineString = true
            currentInlineText = ""

        case "rPh" where inInlineString:
            inInlinePhonetic = true

        case "t" where inInlineString:
            inInlineText = true

        // Value element inside cell
        case "v" where inCell:
            inValue = true
            currentValue = ""

        // Formula element inside cell
        case "f" where inCell:
            inFormula = true
            currentFormula = ""
            currentFormulaType = attributeDict["t"]
            currentSharedIndex = attributeDict["si"].flatMap { Int($0) }
            if attributeDict["t"] == "dataTable" {
                let inputs = ["r1", "r2"].compactMap { attributeDict[$0] }.map { CellRef($0) }
                currentDataTable = (span: attributeDict["ref"] ?? "", inputs: inputs)
            }
            if attributeDict["t"] == "array", let ref = attributeDict["ref"] {
                let anchor = CellRef(currentCellRef)
                let range = CellRange(ref)
                arrayFormulaSpans.append((anchor: anchor, span: ref, range: range))
                sheet?.addArrayFormula(anchor: anchor, span: range)
            }

        // Auto-filter
        case "autoFilter":
            if let ref = attributeDict["ref"] {
                sheet?.setAutoFilter(CellRange(ref))
            }

        // Merge cells
        case "mergeCell":
            if let ref = attributeDict["ref"] {
                sheet?.mergeCells(CellRange(ref))
            }

        // Data validation
        case "dataValidation":
            inDataValidation = true
            currentValidationSqref = attributeDict["sqref"] ?? ""
            currentValidationType = attributeDict["type"] ?? ""
            currentValidationFormula1 = ""
            currentValidationFormula2 = ""

        case "formula1" where inDataValidation:
            inFormula1 = true
            currentValidationFormula1 = ""

        case "formula2" where inDataValidation:
            inFormula2 = true
            currentValidationFormula2 = ""

        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        // Only `<t>` text outside a phonetic run is the cell's text. `foundCharacters` may deliver
        // one `<t>` in several pieces, so the pieces are joined here and decoded at the cell's end.
        if inInlineText {
            if !inInlinePhonetic { currentInlineText += string }
        } else if inValue {
            currentValue += string
        } else if inFormula {
            currentFormula += string
        } else if inFormula1 {
            currentValidationFormula1 += string
        } else if inFormula2 {
            currentValidationFormula2 += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {

        case "v" where inCell:
            inValue = false

        case "f" where inCell:
            inFormula = false

        case "t" where inInlineString:
            inInlineText = false

        case "rPh" where inInlineString:
            inInlinePhonetic = false

        case "is" where inCell:
            inInlineString = false
            inInlineText = false
            inInlinePhonetic = false

        case "c":
            commitCell()
            inCell = false

        case "formula1" where inDataValidation:
            inFormula1 = false

        case "formula2" where inDataValidation:
            inFormula2 = false

        case "dataValidation":
            commitValidation()
            inDataValidation = false

        default:
            break
        }
    }

    // MARK: - Shared Formula Resolution

    func parserDidEndDocument(_ parser: XMLParser) {
        for cell in pendingSharedCells {
            let target = CellRef(cell.reference)
            let ast: FormulaAST
            if let master = sharedFormulaMasters[cell.index] {
                ast = derive(from: master, at: target)
            } else {
                // No master anywhere in the sheet: the group is unresolvable. Say so
                // rather than letting the cell pose as data, matching the `_RAW`
                // convention used for a formula that will not parse.
                ast = .function("_SHARED", [.number(Double(cell.index))])
            }
            sheet?.setCell(
                cell.reference, value: .formula(ast, cached: cell.cached), style: cell.style)
        }
        pendingSharedCells.removeAll()
    }

    /// Shifts a group master's formula onto one of its member cells.
    private func derive(
        from master: (origin: CellRef, ast: FormulaAST), at target: CellRef
    ) -> FormulaAST {
        SharedFormula.translate(
            master.ast,
            rowDelta: target.row - master.origin.row,
            columnDelta: target.column - master.origin.column
        )
    }

    // MARK: - Cell Commit

    /// Resolves the current cell state into a ``CellValue`` and writes it to the sheet.
    /// The array formula that fills a cell, when the cell is one of its members.
    ///
    /// Returns `nil` for the anchor itself, which carries the formula text and is
    /// handled as an ordinary formula cell, and for any cell outside every span —
    /// an empty `<f/>` that belongs to no array formula must keep whatever
    /// behaviour it had.
    ///
    /// - Parameter reference: The cell being closed, in A1 notation.
    /// - Returns: The owning anchor and its span, or `nil`.
    private func arrayFormulaOwner(of reference: String) -> (anchor: CellRef, span: String)? {
        let cell = CellRef(reference)
        for entry in arrayFormulaSpans {
            guard entry.anchor != cell else { return nil }
            guard cell.column >= entry.range.start.column,
                  cell.column <= entry.range.end.column,
                  cell.row >= entry.range.start.row,
                  cell.row <= entry.range.end.row else { continue }
            return (entry.anchor, entry.span)
        }
        return nil
    }

    private func commitCell() {
        guard !currentCellRef.isEmpty else { return }

        let style = styles.resolve(styleIndex: currentCellStyleIndex)

        // Formula cell
        if !currentFormula.isEmpty {
            let ast: FormulaAST
            // silent: fallback to _RAW wrapper on parse failure is intentional
            if let parsed = try? FormulaParser.parse(currentFormula) {
                ast = parsed
            } else {
                ast = .function("_RAW", [.text(currentFormula)])
            }
            if currentFormulaType == "shared", let index = currentSharedIndex {
                sharedFormulaMasters[index] = (CellRef(currentCellRef), ast)
            }
            let cached = parseCachedValue()
            sheet?.setCell(currentCellRef, value: .formula(ast, cached: cached), style: style)
            return
        }

        // A What-If data table. Excel writes the whole table as one self-closing
        // formula element naming its span and the input cells it varies, with no
        // formula text — so it fails exactly as a shared-formula member does, and
        // the table would otherwise read as a grid of unexplained constants.
        if let table = currentDataTable {
            let arguments: [FormulaAST] = [.text(table.span)] + table.inputs.map { .cellRef($0) }
            sheet?.setCell(
                currentCellRef,
                value: .formula(.function("_DATATABLE", arguments), cached: parseCachedValue()),
                style: style
            )
            return
        }

        // An array-formula member. Its `<f>` element is empty because the formula
        // lives at the span's top-left cell, so the same hazard applies as for a
        // shared-formula member and a data table: fall through to the cached value
        // and a computed cell silently becomes a constant. One workbook in the
        // measured corpus loses 225 cells that way.
        //
        // The member is marked as computed *by its anchor* rather than given the
        // anchor's formula. That is the true dependency — the formula evaluates
        // once and fills the rectangle — and copying it would claim each of 120
        // cells independently recomputes the whole array.
        if let owner = arrayFormulaOwner(of: currentCellRef) {
            sheet?.setCell(
                currentCellRef,
                value: .formula(
                    .function("_ARRAY", [.cellRef(owner.anchor), .text(owner.span)]),
                    cached: parseCachedValue()),
                style: style
            )
            return
        }

        // A shared-formula group member. Its `<f>` element is empty: the formula
        // belongs to the group's master and has to be shifted onto this cell. It
        // is still a formula cell, so it must never fall through to the cached
        // value below — that would turn a computed cell into a constant silently.
        if currentFormulaType == "shared", let index = currentSharedIndex {
            let cached = parseCachedValue()
            if let master = sharedFormulaMasters[index] {
                sheet?.setCell(
                    currentCellRef,
                    value: .formula(
                        derive(from: master, at: CellRef(currentCellRef)), cached: cached),
                    style: style
                )
            } else {
                // The master follows this cell in document order. Hold it and
                // resolve when the sheet is fully read.
                pendingSharedCells.append(
                    (reference: currentCellRef, index: index, cached: cached, style: style))
            }
            return
        }

        // Determine cell value from type attribute
        let cellValue: CellValue?

        switch currentCellType {
        case "s":
            // Shared string reference
            if let index = Int(currentValue) {
                if index >= 0, index < sharedStrings.count {
                    cellValue = .text(sharedStrings[index])
                    // The reading travels with the cell rather than the string, because a
                    // caller asks `PHONETIC(B2)` about a position, not about a value.
                    if index < phonetics.count, let reading = phonetics[index] {
                        sheet?.setPhonetic(currentCellRef, reading)
                    }
                } else {
                    // Out of range: use empty string
                    cellValue = .text("")
                }
            } else {
                cellValue = nil
            }

        case "inlineStr":
            // The text is in the cell. `<is>` wins over a stray `<v>`, which the format does
            // not allow here; a cell with only a `<v>` is read as that text rather than
            // dropped, since dropping it would hide data and be wrong in the same way the
            // original defect was.
            if sawInlineString {
                cellValue = .text(XMLText.decoded(currentInlineText))
            } else if !currentValue.isEmpty {
                cellValue = .text(XMLText.decoded(currentValue))
            } else if currentCellStyleIndex > 0 {
                cellValue = .blank
            } else {
                cellValue = nil
            }

        case "str":
            // A string, whatever it looks like. Without this a formula-less `str` cell holding
            // `0000862687` fell through to the number case and lost its leading zeros.
            if !currentValue.isEmpty {
                cellValue = .text(currentValue)
            } else if currentCellStyleIndex > 0 {
                cellValue = .blank
            } else {
                cellValue = nil
            }

        case "b":
            // Boolean
            cellValue = .bool(currentValue == "1")

        case "e":
            // Error
            if let error = ExcelError(rawValue: currentValue) {
                cellValue = .error(error)
            } else {
                cellValue = .error(.value)
            }

        default:
            // Number (no type attribute) or empty
            if !currentValue.isEmpty {
                if let number = Double(currentValue) {
                    cellValue = .number(number)
                } else {
                    cellValue = .text(currentValue)
                }
            } else if currentCellStyleIndex > 0 {
                // Empty cell with a style — record as blank
                cellValue = .blank
            } else {
                cellValue = nil
            }
        }

        if let value = cellValue {
            sheet?.setCell(currentCellRef, value: value, style: style)
        }
    }

    /// Parses the cached value from a formula cell's `<v>` element.
    ///
    /// The cell's `t` attribute says what kind of value it is, and it has to be
    /// consulted: `#N/A` is not the text "#N/A" and a cached `TRUE` is not the
    /// number 1. Without it a formula that evaluated to an error came back as a
    /// string that merely looks like one, which nothing downstream would treat as
    /// an error.
    private func parseCachedValue() -> CellValue? {
        guard !currentValue.isEmpty else { return nil }
        switch currentCellType {
        case "e":
            return .error(ExcelError(rawValue: currentValue) ?? .value)
        case "b":
            return .bool(currentValue != "0")
        case "str", "s":
            return .text(currentValue)
        default:
            if let number = Double(currentValue) {
                return .number(number)
            }
            return .text(currentValue)
        }
    }

    // MARK: - Validation Commit

    /// Resolves the current data validation state and registers it on the sheet.
    private func commitValidation() {
        guard !currentValidationSqref.isEmpty else { return }
        let range = CellRange(currentValidationSqref)

        switch currentValidationType {
        case "list":
            let items = parseListFormula(currentValidationFormula1)
            sheet?.addValidation(range, type: .list(items))

        case "decimal":
            let min = Double(currentValidationFormula1) ?? 0
            let max = Double(currentValidationFormula2) ?? 0
            sheet?.addValidation(range, type: .decimal(min: min, max: max))

        case "whole":
            let min = Int(currentValidationFormula1) ?? 0
            let max = Int(currentValidationFormula2) ?? 0
            sheet?.addValidation(range, type: .integer(min: min, max: max))

        default:
            break
        }
    }

    /// Parses a list validation formula like `"Yes,No,Maybe"` into individual items.
    ///
    /// The OOXML format wraps list items in double quotes; this method strips
    /// those quotes and splits by comma.
    private func parseListFormula(_ formula: String) -> [String] {
        var trimmed = formula.trimmingCharacters(in: .whitespaces)
        // Remove surrounding quotes
        if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        return trimmed.split(separator: ",", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
    }
}
