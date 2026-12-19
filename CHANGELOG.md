# Changelog

> **Tags are `vX.Y.Z` as of 2026-09-01.** Every tag through 0.7.0 was recreated in that form on
> its original commit and the unprefixed tags removed. Commits are unchanged, and SwiftPM treats
> `v0.7.0` and `0.7.0` as the same version, so `exact: "0.7.0"` in a consumer's manifest keeps
> resolving to the same revision. Version *numbers* in this file remain unprefixed.

## [Unreleased]

## [0.37.4] - 2026-12-19

### Changed

- The SwiftZIP requirement accepts 1.x as well as 0.6.0 and later: `"0.6.0"..<"2.0.0"`. SwiftZIP 1.0 and 1.1
  change no existing signature.

## [0.37.3] - 2026-12-16

### Fixed

- **Text stored inline in a worksheet (`<c t="inlineStr"><is>…</is></c>`) is read.**

  The reader ignored `<is>`, so every such cell came back empty with no error. Registrar and
  database exports, report generators and most streaming writers store text this way; a
  workbook of that shape read as a grid of numbers under a blank header row. Found on a real
  registrar export (96 columns, about 1,760 rows) whose header names all read as empty.

  Now read: plain `<t>`, rich-text runs concatenated in order, `xml:space="preserve"`
  whitespace, XML entities and numeric character references, and Excel's `_xHHHH_` escapes
  (decoded the same way as in shared strings). Phonetic runs (`<rPh>`) and `<phoneticPr>` are
  not part of the text, as in the shared-strings parser. An empty `<is/>` is empty text. A
  stray `<v>` beside an `<is>` is ignored; an `inlineStr` cell with only a `<v>` reads as
  that value as text rather than being dropped.

- **A `t="str"` cell with no formula is text.** It used to fall through to the number case, so
  `0000862687` came back as the number 862687 and lost its leading zeros. `t="str"` marks a
  string; formula cells' cached string results were already handled and are unchanged.

### Known issue

- **Writing text into a workbook that has no `xl/sharedStrings.xml` loses that cell on save.**
  Found by the round-trip test for the fix above, and not changed here. The surgical save
  splices `<c t="s"><v>0</v></c>` but only emits parts that were in the source archive, so the
  table the cell points at is never written. The package stays readable and every cell the
  caller did not touch is intact; the cell just written reads back as empty. A no-edit save
  is unaffected and still returns every part byte for byte. Recorded as a known issue in
  `InlineStringReadTests` so the suite flags it when it is fixed.

- **Gate telemetry reaches the corpus again, and `consistency` runs instead of skipping.**
  `.quality-gate.yml` carried `corpusPath: ${ORG_JUDGEMENT_CORPUS:-}` from the 2026-09-12 history
  remediation, which replaced an absolute path so that none would be published here. The gate
  does not expand shell syntax in its config. It used the string as a relative path, so every run
  since created and wrote into a directory literally named `${ORG_JUDGEMENT_CORPUS:-}` in this
  checkout — 485 telemetry files, 2026-09-13 to 2026-10-06 — and none of it reached the corpus.
  `consistency` was pointed at that directory, found no pulse in it, and printed `PASSED` over a
  note saying it had skipped. Exporting the variable changed nothing; it was never read.

  `corpusPath` is now `../Tools/org-judgement-corpus`, a literal relative path: the form the gated
  repositories that sit beside the corpus already use, and one that still publishes no absolute
  path. With it, `--check all` is 46 of 46, 0 errors, 0 warnings, and `consistency` audited the
  run for the first time since the remediation: score 1.00 against a 0.70 threshold, no findings.
  
  `.gitignore` had been taught to ignore that directory, which is what kept it out of sight here
  for three weeks. The entry is removed: if the directory ever comes back it should show up.

  The stranded telemetry was moved, not deleted — out of this repository and into a holding
  directory in the corpus, beside `telemetry/` and unread by anything, with a note on what a
  merge would involve. No source changed. The gate itself is being fixed separately to refuse a
  path it cannot use as written rather than act on it.

## [0.37.2] - 2026-09-29

### Fixed

- **`LOG10(x)` is a function, not a call on column `LOG` row 10.**

  The lexer reads left to right with no list of function names, so letters followed by
  digits is a cell reference — and `LOG10` is a syntactically perfect one. The parser then
  did something reasonable with a cell followed by `(`: it built the immediately-invoked
  form that `LAMBDA(x,x+1)(5)` needs. The result parsed without complaint, serialized back
  out unchanged, round-tripped through a file, and evaluated to `#VALUE!`.

  A cell reference immediately followed by `(` is now read as a function name. Nothing is
  traded away by preferring the function: Excel has no syntax for calling a cell's
  contents — a stored `LAMBDA` is reached through a defined name, and the
  immediately-invoked form applies to a *call's result*, which arrives at that point as a
  `.function` rather than as a bare reference. A **pinned** reference stays a cell, because
  a function name cannot carry `$`.

  Found on a real workbook: 300 cells of `LOG10(Data!B5)` transforming a data table for a
  regression, every one computing zero against the value Excel had written beside it. The
  cached values were right, so nothing was visibly wrong until something recalculated them.

## [0.37.1] - 2026-09-27

**Upgrade from 0.37.0.** That release could corrupt `xl/workbook.xml` when saving an edited
workbook whose `<calcPr>` is written as a pair rather than self-closed — silent damage in a
release whose whole point is not damaging files. Two workbooks in a 2,242-workbook corpus are
written that way, and both were broken by it.

Also in this release: the corpus harness that found it now runs to completion. It held every
worksheet of a workbook in memory at once and was killed by the system 1,384 workbooks into the
first full run, and two of its checks reported correct saves as failures.

### Fixed

- **A `<calcPr>` written as a pair no longer corrupts the workbook part.** Marking a file for
  recalculation matched only the opening tag and replaced it with a self-closing one, which
  left `</calcPr>` behind with nothing to close:

  ```xml
  <calcPr calcId="125725" fullCalcOnLoad="1"/></calcPr></workbook>
  ```

  `xl/workbook.xml` then stopped parsing, so an edited workbook could not be read back — by
  this library or, presumably, by Excel. Both spellings are valid and Excel writes both; the
  whole element is now replaced however it is spelled.

  Introduced in 0.37.0 and found by the first **full-corpus** run: 2,242 workbooks, of which
  exactly **two** write `<calcPr>` as a pair. Every test for the feature used the self-closing
  spelling, which is why nothing caught it — and why the sample of fifty that every other figure
  came from did not either.

- **`save-fidelity` runs to completion, and stops crying wolf.** It joined every worksheet part
  of a workbook into one string to count cells and formulas, for the input and the output both;
  the corpus holds workbooks of nearly eight million cells, and the system killed the first full
  run for memory 1,384 workbooks in. Counting is now done part by part, verified
  measurement-neutral over 50 workbooks × 27 columns before being trusted.

  Two of its checks also failed correct saves. Overwriting a cell that held a formula *should*
  lower the formula count by one — 25 of 2,234 corpus workbooks, each verified against the
  source before the assertion was changed. And a workbook with no `<calcPr>` is *given* one when
  an edit marks it for recalculation, so `0 → 1` is the feature working.

## [0.37.0] - 2026-09-26

**Opening somebody's workbook and saving it no longer destroys it.** Measured over a
fifty-workbook corpus sample, the previous release dropped **816 of 1,440 parts** — 57%,
including every chart, theme, pivot cache and external link — and 49 of 50 workbooks lost at
least one. This release loses none, and an edit to one cell costs 22 bytes rather than a sheet.

The whole of `project/plans/proposals/PROPOSAL_surgical_save.md`, steps 1 through 6.

### ⚠️ Breaking

- **`save(to:)` on a workbook read from a file refuses to overwrite an existing path** unless
  `overwriting: true` is passed. See below. Every `save(to:)` call site in the sibling
  repositories composes its workbook in code and is unaffected.
- **`save()` on a workbook read from a file now preserves that file's archive** rather than
  regenerating one. `save(strategy: .generated)` restores the old behaviour deliberately.

### Added

- **A new cell can be given a style, in a workbook this library did not write.** It used to be
  refused, because a style index is positional — `s="7"` means "the eighth `<xf>` of this file's
  `<cellXfs>`" — and neither way of getting one was safe. Registering into this library's own
  `StyleSheet` handed out index `0`, the file's *first* format, which every cell already
  carrying `s="0"` would then be claimed to share. Adopting the parsed table and regenerating
  would have been worse: `StyleSheet.toXML()` writes a styles part out of `CellStyle`, which
  models a fraction of what a real one holds, so the indices would survive and the formatting
  they point at would not.

  `StylesAppender` edits the file's own `xl/styles.xml` instead. The new `<xf>` goes on the end
  of `<cellXfs>`, its font, fill and border on the end of theirs, each `count` bumped, and every
  index the file already used still means exactly what it meant. A collection the file lacks is
  created in its place in the schema order — `<numFmts>` before `<fonts>`, because Excel repairs
  a styleSheet whose children are out of order by deleting what it could not place.

  `<numFmts>` is keyed rather than positional, so a custom format takes the first id **free in
  that file**: on a real workbook already using 164–205, the appended format became 206.

  Measured on a 105 KB styles part with 584 `<xf>` entries: all 584 unchanged and in order, one
  appended, the part grew 353 bytes, and the cell was written `<c r="ZZ900" s="584">`.

  An *edited* cell is unaffected and still keeps the `s` it had — changing what a cell says is
  not changing how it looks.

- **`StaleValuePolicy`, and an edit now tells Excel to recalculate.** Every formula cell carries
  the value Excel last computed for it; change a precedent and its dependents' caches are lies,
  and a surgical save deliberately leaves those cells alone — so until now nothing in the file
  said so. A save with edits sets `fullCalcOnLoad="1"` on `<calcPr>`, adding the element before
  `<extLst>` if the workbook had none, and correcting an explicit `fullCalcOnLoad="0"`.

  **`.untouched` declines it, and the reason is real.** §18.4 of the proposal amended §3.3 on
  the strength of a workbook: forcing a recalculation is honest when Excel can resolve every
  function in the file and ruinous when it cannot. A Risk Solver model opened without the add-in
  recalculates `_xll.PsiNormal(…)` to `#NAME?` and cascades it, and there the stale cache is
  worth more than the honest one.

  A caller who *has* an evaluator needs no third case: they write the recomputed values in as
  ordinary cell edits and the splice puts them where they belong.

  `save(strategy:staleValues:)`, `save(to:strategy:overwriting:staleValues:)` and
  `saveManifest(strategy:staleValues:)` all take it, with the same default, because a manifest
  describing a different save than the one about to happen would be worse than none.

### Changed

- **`save(to:)` will not write over somebody's model without being told to.** For a workbook
  that was read from a file, writing to a path that already exists now throws
  `SaveError.destinationExists(_:)` unless `overwriting: true` is passed. §3.4 of
  `project/plans/proposals/PROPOSAL_surgical_save.md`.

  The shape this guards is the one the surgical save exists to serve — open a model, change a
  cell, write it back over itself — and it is the one that destroys the original if anything
  goes wrong on the way. The check runs **before** anything is generated or written: a guard
  that fires after truncating the file destroys the model *and* reports an error, which leaves
  the caller believing nothing happened.

  A workbook composed in code is unaffected. It has no origin, so there is nothing of
  somebody's that it could be standing on, and refusing there would break every caller that
  regenerates a report over yesterday's copy. Every call site in the sibling repositories
  composes in code, so this breaks none of them.

  `save(to:)` also takes `strategy:` and `staleValues:` now, matching `save(strategy:staleValues:)`.

- **`save(to:)` writes atomically.** The bytes land in a temporary file that replaces the
  destination only once all of them are written, so a failure partway through leaves the
  previous file intact rather than a truncated one. This applies to every workbook, composed
  or read.

### Added

- **`save-fidelity`, an executable** — the pass/fail for
  `project/plans/proposals/PROPOSAL_surgical_save.md`, over a corpus of real workbooks.

  ```
  swift run save-fidelity ~/Documents --edit replace --out splice.tsv
  ```

  Three modes. `--edit none` opens each workbook and saves it, and every part should come back
  byte for byte — the number that went from 816 parts lost out of 1,440 to zero. `--edit
  replace` overwrites a populated cell; `--edit insert` writes past the end of the sheet,
  forcing a new `<row>` and a wider `<dimension>`. Each run reports whether anything was lost,
  whether the result re-reads with the edit in it, whether every *other* sheet stayed
  byte-identical, and whether the in-sheet elements a regeneration would have dropped are still
  there.

  An executable rather than a test, for the reason this family keeps rediscovering: a run over
  thousands of files prints only at the end, cannot resume, and cannot be told from a hung one.
  A row per workbook, flushed, with the output file as the resume state and a marker naming the
  file being opened — one corpus workbook takes ten minutes and two earlier runs stalled on the
  same one.

  It exists because the runs that produced §18 and §19 of the proposal lived in a throwaway
  package outside the repository, and a gate that cannot be re-run is not a gate.

### Changed

- **`Worksheet.originPart` is public.** The part path is the only thing that tells a caller what
  kind of sheet it has: the reader has no parser for a chart sheet, so one arrives looking like
  an ordinary empty worksheet — and in a real corpus workbook it arrives *first*, which is what
  `sheets.first` reaches for. A caller meaning to edit a worksheet can now check for
  `xl/worksheets/` rather than learning the difference from a thrown `SaveError.spliceFailed`.
  It is also what `SaveManifest` reports against.

- **An edited sheet is now spliced, not regenerated.** Step 4 of
  `project/plans/proposals/PROPOSAL_surgical_save.md`, and the end of the arc: step 3 stopped an
  edit costing the workbook, and this stops it costing the sheet.

  `WorksheetSplicer` edits the `<c>` elements whose cells changed in the sheet's own XML and
  leaves every other byte where it was — so conditional formatting, hyperlinks, page setup,
  sheet protection, `<sheetPr>`, row heights and the `<drawing r:id=…>` anchor all survive an
  edit. The anchor matters most: without it the chart part stays in the archive with nothing
  pointing at it, and the file opens cleanly with a picture missing.

  Measured on a real 1.6 MB sheet, writing one cell: **22 bytes changed, two parts touched**,
  and 4,063 shared-formula cells and 304 error cells came through untouched. Before this the
  whole sheet was rebuilt.

  It also means the index tables usually are not written at all. A splice reuses the style and
  string indices already in the file and only appends when a genuinely new string has to go on
  the end, which is §3.3's append-only rule arriving for free.

  Refused rather than guessed at, because each would break a cell the caller never touched:
  editing the **master** of a shared formula (its followers carry only its `si`), editing the
  **anchor** of an array formula (its span would be left stale), and adding a **styled** new
  cell (see below).

- **`save()` no longer destroys the file it was read from.** A workbook read with
  `Workbook(xlsxData:)` or `Workbook(contentsOf:)` is now written by putting its own archive
  back and substituting only what an edit made wrong. One composed in code is written from the
  in-memory model exactly as before; the strategy follows provenance, not an argument.

  Measured over the same fifty-workbook corpus sample, before and after:

  | | before | after |
  |---|---|---|
  | workbooks losing at least one part | 49 of 50 | **0 of 50** |
  | parts lost | 816 of 1,440 (57%) | **0** |
  | chartsheets surviving | 0 of 5 | **5 of 5** |
  | `<externalReferences>` surviving | 0 of 2 | **2 of 2** |
  | `<calcPr>` surviving | 0 of 50 | **50 of 50** |

  Charts, themes, pivot caches, external links, comments, document properties, printer
  settings and per-sheet relationships all survive, as do the in-sheet elements this library
  has never modelled — conditional formatting, hyperlinks, page setup, and the `<drawing>`
  anchor without which a chart part is orphaned. A real 33-part model round-trips byte for
  byte, in the original entry order.

  Parts this library *owns* are preserved too, not rebuilt. `xl/workbook.xml` is the case that
  matters: regenerating it produced a correct `<sheets>` list and dropped `<calcPr>`,
  `<bookViews>` and `<externalReferences>` — the table that says what `[2]` means in
  `'[2]Oil&Gas'!AZ3`, without which the formula survives as a reference to nothing.

  Editing a cell rewrites that sheet's part and the two index tables it writes into, and drops
  `xl/calcChain.xml` along with its content-type override. Splicing the sheet instead — so an
  edit costs nothing at all — is step 4.

  `save(strategy: .generated)` keeps the old behaviour for callers who want a clean rebuild.
  Step 3 of `project/plans/proposals/PROPOSAL_surgical_save.md`.

### Added

- **`Workbook.save(strategy:)`** — see above.

- **`SaveStrategy`, `SaveManifest`, `SaveError`, `Workbook.defaultSaveStrategy`,
  `Workbook.saveManifest(strategy:)`, `Worksheet.changedCells`,
  `Worksheet.hasUnsavedChanges`** — what a save *would* do, before anything changes what it
  does. Step 2 of `project/plans/proposals/PROPOSAL_surgical_save.md`.

  A workbook read from a file now remembers the archive it came from, and a worksheet records
  the cells written since. `saveManifest(strategy:)` reports which parts a save would rewrite,
  preserve, splice or drop, and whether the edit makes cached values stale. `save()` itself is
  unchanged: it still regenerates the archive from the in-memory model and still drops the
  parts this library does not model. Changing that is step 3.

  `defaultSaveStrategy` follows provenance rather than an argument — a workbook composed in
  code is `.generated`, one read from a file is `.surgical` — so the destructive path cannot be
  reached by forgetting a parameter.

  The owned set is asked of the writer, not the reader. Open question 15.1 hoped the reader
  could record the paths it consumed; it consumes strictly more than the writer emits
  (pivot tables, pivot caches, per-sheet relationships), so deriving it that way would mark
  those as rewritten and drop them.

### Changed

- Reading a workbook no longer unpacks the archive twice. The reader keeps the entries it
  already has.

### Fixed

- **A text value written into a workbook that was read no longer relabels an unrelated cell.**
  A cell holds an *index* into the shared string table, not the string. The reader parsed
  `xl/sharedStrings.xml` into a local array and never filled the workbook's own table, so the
  first text a caller wrote took index `0` — which in the file already meant something else.
  Every sheet copied through unspliced carries indices into that table, so the damage was not
  limited to the cell being written. The table is now adopted in file order, and appended to.

  Found by a splicer test asserting that a new string goes on the *end*; the same defect class
  as the pivot tables the reader parsed correctly and `init(xlsxData:)` dropped, and the comment
  there now has company.

- **Adding a *styled* new cell to a workbook that was read is refused** rather than given a
  colliding style index. The reader parses `xl/styles.xml` into its own type and does not fill
  the workbook's `StyleSheet` either, so allocating an index would hand out `0` — the file's
  first format, which every cell already carrying `s="0"` would be claimed to share. A new cell
  with no style is unaffected: it gets no `s` attribute, which means the default format.
  Loading the style table is what would lift this.

- **Editing a chart sheet is refused rather than silently flattening it.** A chart tab is a
  `<sheet>` entry pointing at `xl/chartsheets/sheetN.xml`, and nothing here parses that part,
  so it arrives looking like an ordinary empty worksheet — first in the tab order, in the
  corpus workbook this was found in, which is what `sheets.first` reaches for. Writing
  worksheet XML over that part would put a blank grid where a chart was, so
  `SaveError.spliceFailed` is thrown instead.

- **An array formula's members are no longer written as an empty `<f/>`.** Excel stores a CSE
  array formula once, at its anchor, whose `t="array" ref=` names the rectangle it fills; the
  other cells of the span carry a cached value and no `<f>` element. The writer emitted `<f/>`
  for them — an `<f>` with no formula in it — on the stated grounds that this is what Excel
  does.

  It is not. Measured across the corpus, **32,826** array-member cells carry no `<f>` and not
  one carries an empty `<f/>`. A member is now written as its cached value alone, self-closing
  when it has none. The anchor is unchanged, and a reader rebuilds the span from its `ref`, so
  a saved workbook still reports every member as array-entered.

  Found by a read-write round trip over a fifty-workbook corpus sample, which gained 13 formula
  cells in one workbook: the anchor's span was fourteen cells. That workbook's formula count now
  matches its source exactly. See `project/plans/proposals/PROPOSAL_surgical_save.md` §18.3a.

## [0.36.0] - 2026-09-21

### Added

- **`WorkbookValueProvider.isArrayEntered(at:inSheet:)`** — whether a cell's formula was
  entered with `Ctrl`+`Shift`+`Enter`. The reader already recorded each array formula's anchor
  and span, because a member of the span is computed by its anchor rather than independently;
  this exposes that fact where an evaluator can reach it. Members count as array-entered along
  with the anchor, so containment is the test rather than identity.

  It matters because it picks between two readings of one formula text: array-entered, a range
  means the whole range; normally entered, Excel implicitly intersects it against the formula's
  own row or column wherever a single value is expected.

### Changed

- Requires SwiftExcelCore **0.19.0**.


## [0.35.0] - 2026-09-20

### Fixed

- **A shared formula moved columns its master had pinned with `$`.** The lexer stripped the
  `$` from a whole-column or whole-row reference to read the letters and never recorded that it
  had been there, so `$BE:$BE` and a bare `BE:BE` reached the parser identically. Every copy of
  the formula then walked that column along with it.

  Measured in `Display vs Paid Performance Excel.xlsx`, which carries **13,821 shared
  followers** on one sheet. Its master is

  ```xml
  <c r="BP11"><f t="shared" ref="BP11:BZ11" si="34">
    SUMIFS($BE:$BE,$AZ:$AZ,BP$2,$AY:$AY,BP$3)
  </f></c>
  <c r="BV11"><f t="shared" si="34"/><v>43375</v></c>
  ```

  `BV11` is six columns right of the master, so Excel reads the pinned `$BE`, `$AZ` and `$AY`
  where they are and moves only `BP$2` and `BP$3`. We moved all five, producing criteria
  columns of page-region names tested against a year of `2013` — matching nothing, so **120
  cells read `0`** where Excel had a number, in a formula whose every part looked plausible.

  `SharedFormula.shift(_:rowDelta:columnDelta:)` honoured `absoluteColumn` correctly the whole
  time. It was never told. `FormulaToken.columnRef` and `.rowRef` now carry the marker, and
  each end of a span keeps its own — Excel pins them independently.

  Two existing tests asserted the wrong behaviour and passed: they compared `$E:$E` against a
  column-*relative* `CellRef`. They now assert the `$`, with a third covering the bare form.

### Added

- **`$BE:BG` parses** — one end pinned and the other not, which Excel writes and which was
  rejected outright before, because only the half carrying a `$` is recognisable as a column on
  its own. The same for `$2:3`.


## [0.34.0] - 2026-09-20

> **This entry landed one commit after the tag.** It was written by a script that failed its
> own assertion, in the same shell statement that cut and pushed `v0.34.0` — and nothing
> between them stopped on the failure. The tag points at the right code; it just does not
> contain the note describing it. Recorded rather than rewritten, since the tag was already
> pushed.

### Added

- **The pivot axes, resolved to names**, which is what `GETPIVOTDATA`'s field/item pairs need.
  `PivotTableParser` now reads `rowFields`, `colFields`, `pageFields`, `firstHeaderRow`,
  `rowPageCount`, and each data field's source field — and `PivotCacheParser` reads the names
  those indices count in.

  **`xl/pivotCache/` is opened, and the original insight survives intact.** Field identity in
  a pivot table definition is positional — `<field x="4"/>`, `fld="11"`, `<pageField fld="9"/>`
  — and only `pivotCacheDefinition*.xml` carries `<cacheField name="…"/>`. The distinction is
  **definitions versus records**: in the corpus workbook that is 7 definition parts of
  0.8–12 KB read for a list of strings, against 2 record parts never opened. Nothing is
  aggregated; the values still come off the worksheet where Excel rendered them. Definitions
  are shared — 50 pivots behind 7 caches — so each is read once per workbook.

  `<field x="-2"/>` becomes `PivotAxisField.dataFieldNames` rather than an index: it marks
  where the data field *names* are rendered, and 15 of the corpus workbook's 50 pivots carry
  it. An index the cache cannot name is **dropped, not invented** — a layout claiming four row
  fields whose names match nothing describes a table that does not exist and would put the
  label columns out by one.

  Verified against the file rather than only against fixtures: 50 pivots, 15 with the
  pseudo-field, 40 with page fields, 0 with an unresolved row axis, every figure matching an
  independent count from the raw XML. That check is here because the last pivot feature parsed
  correctly, adopted correctly, and shipped inert.

- **`RelationshipsParser.declaredRelationships(data:)`** — the relationships a part declares,
  where a part that cannot be read declares none. Used only where the question is optional
  (which pivots a sheet renders, which cache backs a pivot); the workbook's own `.rels` still
  throws, because a package unreadable there has no sheets and an empty workbook would be a
  lie about the file.

### Fixed

- **Two `try?` discards in the reader**, replaced rather than annotated. Both parsed a `.rels`
  part and threw the error away; the failure is now produced as a value once and each caller
  decides what it means. Gate back to 0 warnings.

### Changed

- Requires SwiftExcelCore **0.17.0** for `PivotAxisField` and the axis-carrying
  `PivotTableLayout`.


## [0.33.1] - 2026-09-20

### Fixed

- **`Workbook(xlsxData:)` dropped the pivot tables it had just read.** The reader populates a
  workbook of its own and the initializer copies from it field by field — `replaceSheets`,
  then `namedRanges` — so anything the reader learns and that list does not mention is
  silently lost. The parser was correct, the adoption was correct, and
  `Workbook.pivotTables` came back empty for every file.

  Found by probing a real workbook: 52 sheets, 38 sheet relationships naming a pivot, each
  part resolving and parsing correctly in isolation, and zero pivots on the workbook. Every
  piece worked and the assembly did not.

## [0.33.0] - 2026-09-20

### Added

- **Pivot table definitions are read**, for `GETPIVOTDATA`. Per table: the `location ref`, the
  `firstDataRow`/`firstDataCol` offsets, the `dataField` names in order, and the two
  grand-total flags. `Workbook.pivotTables` exposes them and `WorkbookValueProvider` answers
  `CellValueProvider.pivotTables()`.

  **`xl/pivotCache/` is never opened.** A pivot table's values are already rendered onto the
  worksheet and cached there like any other formula result, so `GETPIVOTDATA` is a lookup into
  a rendered table rather than a recomputation — it aggregates nothing. One corpus workbook
  carries **76 cache parts** and needs none of them; the parser takes five attributes out of a
  definition that is typically 5 KB and ignores the rest.

  **An absent grand-total attribute means the total is rendered.** The format defaults both
  flags to on, so a reader treating "missing" as `false` would lose the row `GETPIVOTDATA`
  asks for most often.

  The grand total is the last row of `ref` when `rowGrandTotals` is on — never a row matching
  the label `"Grand Total"`. Measured: a pivot in `Dot Com YTD Performance Report 6 20.xlsx`
  with `rowGrandTotals="0"` ends on a row reading **`"KEY Total"`**, a *subtotal*, which a
  label match would have taken for a grand total and reported quietly. Reading the attributes
  avoids that and the locale trap beside it — the same label is `"Gesamtergebnis"` in German.

- **`WorkbookValueProvider.sheetNames()`**, so a 3-D reference — `SUM('Q1:Q4'!B7)` — resolves
  against a workbook read from a file. The provider had the sheets all along and no way to say
  their order.

### Changed

- Requires SwiftExcelCore 0.16.0 for `PivotTableLayout`.

## [0.32.0] - 2026-09-20

### Changed

- **The test suite runs on Swift Testing.** All 43 files, 847 tests. The project standard is
  Swift Testing and this suite had never been moved; SwiftZIP's already was, which is how the
  gap surfaced. No source or public API changed — this is a test-target change only, and
  consumers see nothing.

  The count is the check, not a statistic: a `func testX` left without `@Test` still compiles
  and simply stops running, so a silent loss would have looked like success. 847 in 43 suites
  before, 847 in 43 after.

  Converting the assertions made the suite's real weaknesses visible to the gate, which
  `XCTAssert*` had been hiding inside calls the auditor cannot see into. Seventeen exact
  floating-point comparisons were `XCTAssertEqual` on two `Double`s; every one compares a value
  stored and read back unchanged, so exactness is the actual claim and `.isEqual(to:)` names it.
  109 tests read as assertion-free because they delegated to a helper holding the assertion; the
  helpers are gone and each test now asserts at its call site. The remaining 49 weak assertions
  were strengthened against the sources rather than made to pass — `!= nil` became equality
  against the value the test actually wrote, and the Sendable tests, which previously proved
  conformance only by compiling, now send a value across a task boundary and assert it arrives
  unchanged.

### Documentation

- **README and `project/master_plan.md` reconciled against what the package actually is.**
  Both still described the package as it stood before 0.13.0. The README advertised
  "Formula Evaluation" and "62 Built-in Functions" as headline features and called SwiftZIP
  "the only package dependency"; the master plan listed `FormulaEvaluator`,
  `FunctionRegistry`, `ExcelFunction` and `EvalError` in its type table alongside the whole
  SwiftExcelCore vocabulary, so about half that table named types this package no longer
  defines.

  None of it was wrong when written — it went stale in 0.12.0 and 0.13.0 and nothing
  recompiles a README. Corrected here rather than at the next feature release, since a
  front page promising an evaluator that left seven months of releases ago is the kind of
  error a new consumer hits first. File and test counts updated with it (49 source / 49 test
  / ~1414 tests -> 35 / 43 / 847), and the drop recorded as what it was: 170 tests to
  SwiftExcelCore and 546 to SwiftExcelFunctions with the code they cover, none deleted.

## [0.31.1] - 2026-09-19

### Fixed

- **A data validation over a whole column applied to one cell.** `WorksheetParser` builds
  ranges with `CellRange(_: String)`, which read `A:A` as `A1` and `3:3` as a range in column
  **zero**. Four attributes read out of real files go through it — an array formula's `ref`,
  `autoFilter`, `mergeCell`, and a validation's `sqref` — and a validation over a whole column
  is ordinary. Fixed in SwiftExcelCore **0.14.0**, which this now requires.

### Changed

- **`DefinedNameResolver.wholeSpan` delegates to `CellRange.wholeSpan(from:to:)`** instead of
  carrying its own copy of the rule. The copy here was the **correct** one — which is why
  whole-column defined names round-tripped across 161,901 of them while `CellRange(_:)` was
  answering `A1`, and why the defect went unfound: the path that mattered most had quietly
  been fixed already, somewhere else. One rule, one place, and the place is the type the rule
  is about.

## [0.31.0] - 2026-09-19

### Added

- **Array constants parse and serialize: `{1,2,3;4,5,6}`.** Core Excel syntax that this
  package could not read at all — the lexer had no `{`, `}` or `;` token, so the first brace
  ended parsing. The gap looked like a decision nobody had got to; it was simply missing.

  Columns by comma, rows by semicolon. Those are the **file format's** separators and the only
  ones a reader ever sees: a workbook saved in a locale that displays `\` between rows still
  holds `;` in its XML, so nothing here is locale-dependent.

  Only constants go inside — numbers, text, booleans and errors, optionally signed. A
  reference, a name, a function call or a nested array is refused, as Excel refuses them. A
  leading sign is folded into the number, so `{-1,2}` holds `.number(-1)` and every element of
  an array constant is a literal *in the tree*, not only in the grammar. That is what lets
  `FormulaAST.arrayConstant` promise its contents to consumers that do not walk them.

  A ragged constant is a syntax error, not a 2×2 with a hole — `{1,2;3}` is refused, which is
  Excel's rule and also spares a `CellMatrix` initialiser from rejecting it later and less
  clearly.

  Shared-formula translation returns one unchanged: there is nothing inside to shift, so every
  copy gets the same array.

  Requires SwiftExcelCore **0.13.0** for `FormulaAST.arrayConstant`.

  Found from the side. A test in SwiftExcelFunctions wanted a two-row array to check that
  `ROWS` still counts an array from its values, and could not spell one.

## [0.30.0] - 2026-09-19

### Fixed

- **`1:1` — a whole row written without `$` — never parsed, and the code to parse it was
  already there.** `parsePrimary` matched `case .number(let value)` first and returned the
  number; the guarded `case .number(let value) where rowIndex(of: value) != nil && peek ==
  .colon` sat *below* it, and a `switch` takes the first case that matches. `1:1` lexed as a
  number, matched the plain case, and the colon became `unexpectedToken`. The whole-row
  branch had a doc comment explaining the rule it implements and could never run.

  Moved above the plain case, with the ordering requirement written down beside it. A number
  that is not followed by a row pair rewinds and parses as a number, so arithmetic is
  untouched.

  The `$3:$3` form was unaffected throughout — it lexes as `.rowRef`, a different case
  entirely — which is why this survived: the absolute spelling worked, and the shorthand's
  failure looked like a feature nobody had written yet.

  Found from the other end. `COLUMNS(1:1)` is a conformance question in SwiftExcelFunctions,
  and it could not be written into the workbook to *ask* Excel — the emit step reported "could
  not parse, writing it as text instead" for seven rounds, and the row was dismissed each time
  as a harness artifact.

## [0.29.0] - 2026-09-17

### Fixed

- **A whole column in a shared formula stays a whole column.** A shared formula is stored once
  and translated for each cell it covers, by adding the row and column offsets to every
  relative reference. `D:D` is held as rows 1 through 1,048,576 — the full span, because that
  is what it selects — so the translation walked it off the bottom of the sheet and every copy
  but the first became `#REF!`.

  Not a special case: **a whole column has no row to shift.** It already covers every row, so
  no offset can change which cells it names. Same for a whole row and a column offset; a span
  full in both directions shifts in neither, which falls out rather than needing a third rule.

- **A reference pushed off the sheet is `#REF!`.** The guard checked only the near edges, so a
  reference at the last row shifted down became row 1,048,577 — a position that cannot exist,
  carried as though it could.

- **A newline in a cell is a newline.** Excel writes an embedded carriage return as the literal
  text `_x000D_`; it is the format's escape for characters XML cannot carry, and nothing here
  decoded it. A report read `Total_x000D_(net of tax)`, and — worse, because it is invisible —
  any lookup key, `SUMIF` criterion or equality test carrying those eight characters matched
  nothing and answered zero while looking right.

  The writer encodes the same way, so a string with a line break survives a round trip, and an
  existing `_x000D_` in someone's text is written `_x005F_x000D_` and comes back unchanged
  rather than turning into a carriage return.


## [0.28.0] - 2026-09-17

### Added

- **`LAMBDA(…)(args)` parses.** The immediately-invoked form, where what is called is written
  in place and has no name. The grammar required a call to begin with an identifier, so this
  reported `unexpectedToken(expected: "end of expression", found: "(")` — the last of the three
  `LAMBDA` shapes in the corpus and the only one the parser could not read.

  It matters more than its rarity suggests: a `LAMBDA` cannot call itself by name without a
  defined name, and adding one is a manual step. Two conformance rounds were lost to a
  `depthProbe` nobody had added, each reporting *first refused: 1* for a limit that cannot
  refuse at depth 1. Self-application is how a recursive lambda is written with nothing added
  to the file, and it is what finally measured Excel's 4,096.

  Postfix and looping, because calls chain: `add(3)(4)` is how currying is written, with no
  name between the two calls. An ordinary `SUM(1,2)` is untouched and still parses to
  `.function` — the registry looks names up and the serializer writes them.

### Changed

- **SwiftExcelCore 0.12.0** for `FormulaAST.call`. `SharedFormula` shifts the callee as well as
  the arguments: a lambda's body can hold relative references, and shifting one without the
  other would be a formula reading one row and computing on another.


## [0.27.0] - 2026-09-17

### Changed

- **SwiftExcelCore 0.11.0**, which adds `CellValue.lambda` and `ExcelError.calc`. The writer
  handles both: a lambda in a cell is written as the formula cell it really is —
  `<f>_xlfn.LAMBDA(…)</f><v>#CALC!</v>`, the rule in the formula and the error saying a
  function is not a value — and a cached lambda result caches `#CALC!`.

  The captured frame is deliberately dropped on the way out. It is a fact about the evaluation
  that produced the value, the file format has nowhere to put it, and a lambda read back from
  a file closes over the workbook, which is where it started.


## [0.26.2] - 2026-09-17

### Fixed

- **A whole-sheet span kept the form it was written in.** `[1]AVP!$1:$1048576` is every row,
  and every row is also every column, so both branches of the short-form rule matched it and
  the column branch won by being written first. It came back `A:XFD` — the same cells, a
  different form, and the `$`s gone.

  Which form the file used is not recoverable from the cells, since the two forms select the
  same ones. It is recoverable from the markers: `$1:$1048576` has absolute rows and relative
  columns, `$A:$XFD` the reverse. The half carrying a `$` now chooses.

- **An external-workbook reference is no longer quoted when Excel leaves it bare.** Excel
  writes `[1]AVP!…` unquoted and `'[2]LBO Sources and Uses'!…` quoted, with the brackets
  *inside* the quotes — so the quoting test belongs to the name past the `[n]` prefix, not to
  the whole string. Testing the whole string quoted every external reference, because `[` is
  neither a letter nor a digit.

  Both were found by a round trip over 2,240 workbooks: of **158,132 defined names, these 54
  were the only ones that did not come back identical**, all of them `_bdm.<guid>.edm`
  external-link entries across three versions of one operating model. No user typed those
  names and no user would have seen them change.


## [0.26.1] - 2026-09-17

### Fixed

- **A large number no longer takes the process down.** The writer spelled a whole number `3`
  rather than `3.0` by asking
  `n.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(n)) : String(n)`. The test for
  whole-ness is right and the conversion under it is not: **every** Double past `Int.max` is
  integer-valued, because at that magnitude the format has no fractional bits left — so the
  guard admits precisely the numbers `Int` cannot represent, and traps on them.

  This was not a throw a caller could catch and report. It was `SIGTRAP`, and it killed the
  process from inside `worksheetXML(sheet:)`. A corpus round trip found it at a workbook
  holding a value near 1e19, 55 files into 2,240.

  The expression stood at five call sites across `Workbook`, `FormulaSerializer` and
  `StyleSheet` — cell values, cached formula results, row heights, validation bounds, font
  sizes and formula literals. All five now go through `NumberText.of(_:)`, which asks
  `Int(exactly:)` rather than testing the range itself. That distinction earned its place: the
  first repair here checked `number <= Double(Int.max)` and had the same defect one layer up,
  since `Double(Int.max)` is not `Int.max` but the next representable value *above* it.

  Infinity and NaN are clamped rather than written as `inf` and `nan`, which are not valid
  `xsd:double` and which Excel reports as a damaged file.


## [0.26.0] - 2026-09-17

### Fixed

- **A workbook keeps its defined names.** The reader parsed every `<definedName>`; the writer
  emitted none. A file read by this package and written back came out with an **empty Name
  Manager**, and nothing said so — the file opened, and the loss was discovered later with
  nothing to connect it to us.

  Measured across 2,240 workbooks: **1,022 define names, 161,901 names in all**, median 10 per
  workbook. The largest single model carries **47,106** — a sell-side equity model, which is
  to say exactly the sort of file whose author would notice.

- **A whole-column or whole-row name is a reference again.** `isReference` required a letter
  *and* a digit in each half, so `$D` failed and `amounts = Expenditures!$D:$D` was read as
  something that is not a range at all. The evaluator then summed its text:
  `SUMIFS(amounts, …)` answered **zero across 1,058 cells** in one corpus workbook. Both forms
  now read as the ranges they are, absolute markers and all.

### Added

- **`Workbook.define(_:as:scope:hidden:attributes:)`** — a public way to add a name.

  Its refers-to text is *derived from the target* when the file is written, rather than
  supplied beside it, so there is nothing to keep in step. A caller needing a form this
  package does not parse passes `.unparsed("…")` and says so in the type.

- **`NamedRange.isHidden` and `.attributes` are read and written.** **74,992 of the corpus's
  161,901 names — 46% — are hidden**: filter ranges, print views, the `.wvu.` scaffolding
  Excel writes for custom views. A round trip that kept the target and dropped the flag would
  surface half of every Name Manager; on the 47,106-name model, twenty thousand names
  appearing where none were visible.

### Changed

- **A name the reader cannot parse is `.unparsed`, not `.formula(.text(…))`.** Requires
  SwiftExcelCore 0.10.0.

  The old fallback kept the characters and claimed the name **was a text constant** — a claim
  that gets acted on. Written back it gains quotes, so `Expenditures!$D:$D` becomes the string
  `"Expenditures!$D:$D"` and `42` becomes `"42"`.

  This is what makes reconstructing a name's text from its target safe rather than ambitious.
  `.unparsed` round-trips by the identity function, so **byte-exactness is available for every
  name from the start**, and each shape the reader parses is an opt-in promise with a test
  behind it. One test asserted the old behaviour and is reversed, keeping the reasoning that
  survived: *keeping what the file said beats discarding the name or inventing a cell for it.*

- **The writer's rules, each chosen so no second copy of anything is needed:** a full span is
  written `$D:$D` rather than `D1:D1048576`, because the expansion is visible in the Name
  Manager; a sheet name is quoted only where Excel quotes it; `CellRef` already carries its
  own `$` markers. Output is stable — a workbook written twice is the same bytes.

## [0.25.0] - 2026-09-12

### Changed

- **This repository's history was replaced.** The code is unchanged; what was removed is
  history, not source.

  The previous history contained material belonging to an unrelated project, added by a
  scaffolding refactor on 2026-08-04 and deleted from the working tree on 2026-09-04. Deleting
  a file does not remove it from git history, and this repository has been public throughout,
  so the material remained retrievable from every commit and every release tag that contained
  it. A force-push would have left the objects fetchable by direct SHA until GitHub expired
  them; the repository was deleted and recreated instead, which destroys the object store
  outright.

  **Tags v0.6.0 through v0.24.1 no longer exist.** This release is 0.25.0, deliberately above
  all of them, so that no version number points at two different commits — which would
  otherwise break SwiftPM's trust-on-first-use fingerprints for anyone who had resolved an
  older version. If a resolve fails with *"does not match previously recorded value"*, delete
  the package's resolved state and resolve again.


## [0.24.1] - 2026-09-10

### Fixed

- **A long identifier crashed the lexer**, and with it any process reading the workbook.

  `parseCellReference` accumulated the column in base 26 and checked the bound only
  after the loop, so fourteen or more letters overflowed `Int` before anything could
  reject them: `Swift runtime failure: arithmetic overflow`. The guard below the loop
  never ran.

  This is not an exotic input — `AnnualIncreasePct2022` is enough, which is to say an
  ordinary defined name. It was found by a real workbook while enumerating the corpus for
  something else, and it means `Workbook(xlsxData:)` could be killed by a file rather
  than throwing. The bound is now checked during accumulation, rearranged so the
  multiplication never happens unless its result is known to fit.

- **`é1` was read as a cell reference.** `Character.isLetter` is true for accented
  letters, and `é`'s uppercase scalar is 201, so `201 - 64` gave column 137. A wrong
  answer rather than a crash, and the harder of the two to notice. Column letters must
  now be ASCII.

## [0.24.0] - 2026-09-10

### Added

- **Phonetic readings are kept, and reachable by cell reference.**

  0.23.2 stopped `<rPh>` text corrupting cell values by discarding it. This keeps it
  instead: `SharedStringsParser.parseEntries(data:)` returns each value paired with its
  reading, the reader threads them to `WorksheetParser`, and the reading is recorded
  against the *cell* rather than the shared string — because `PHONETIC(B2)` asks about a
  position, and two cells may share a value while differing in how it is read.

  `WorkbookValueProvider.phonetic(at:)` surfaces it, satisfying the requirement added in
  SwiftExcelCore 0.8.0. The map is sparse: a workbook outside a Japanese locale records
  nothing and every lookup answers `nil`.

  `SharedStringsParser.parse(data:)` still returns values only and is unchanged for its
  callers. Requires SwiftExcelCore 0.8.0.

## [0.23.2] - 2026-09-10

### Fixed

- **Furigana was being concatenated into cell values.**

  A Japanese workbook stores the reading of a name in an `<rPh>` sibling of the text
  runs — the cell says 山田, and `<rPh>` says ヤマダ, which is how to pronounce it rather
  than part of what it says. `<rPh>` carries its own `<t>`, and `SharedStringsParser`
  matched `case "t" where inSI`, so it accumulated those too. A two-name string with
  two readings returned 山田ヤマダ太郎タロウ where the value is 山田太郎.

  This was a corrupted value rather than a missing feature: wrong for every function
  that reads the cell, not only for a phonetic one, and invisible to a reader who
  cannot tell the two scripts apart — which is why it survived until someone went
  looking for something else. Ordinary rich text still concatenates its runs, and a
  regression test covers that path alongside.

  The phonetic text is still discarded. Exposing it is a separate change.

## [0.23.1] - 2026-09-08

### Changed

- **`SwiftExcelCore` is pinned `from:` rather than `exact:`.**

  Every recorded justification for the exact pin was a *lower* bound — "from 0.12.0
  it depends on SwiftExcelCore" — and none required exactness. The stricter form had
  a cost: when `DependencyGraph` moved to Core and this package took 0.6.0, any
  consumer still on a SwiftExcelFunctions that wanted Core 0.5.0 could not resolve at
  all. Two `exact:` pins on the same shared package deadlock the moment they differ.

  The underlying constraint is real and unchanged: SwiftPM must unify the family on
  one SwiftExcelCore, because two versions would mean two `CellValue` types and
  nothing would typecheck. `from:` enforces that *better* than `exact:` — it picks
  the highest version satisfying everyone rather than refusing.


## [0.23.0] - 2026-09-08

### Changed

- **`DependencyGraph` moved to SwiftExcelCore**, where it is built from
  `CellAddress` and `FormulaAST` rather than from a file format.

  Its designated initialiser there is `init(cells:provider:)` — an explicit address
  set and a `CellValueProvider`. That is what the old one already read off a
  `Worksheet`: `sheet.name` and `sheet.cells`, a name and a dictionary from
  reference to value. The type was already written against that abstraction and had
  simply never been given it.

  **Nothing here changes for callers.** `init(workbook:)`,
  `init(sheet:including:)` and `init(workbook:including:)` keep their exact
  signatures and semantics as an extension over the moved type, and
  `import SwiftXLSX` still sees `DependencyGraph` by its plain name through
  `SwiftExcelCoreExports.swift` — the same re-export that already carries
  `CellValue` and `FormulaAST`.

  All 771 tests pass **unmoved**, including the three `DependencyGraph` suites,
  which is the evidence that the move is behaviour-preserving.

  What stays here is the part that genuinely involves a file: enumerating a
  workbook's addresses, which a `CellValueProvider` cannot do — it answers "what is
  at this address?" and cannot be asked "which addresses do you have?". A
  `Worksheet` can, because it holds the dictionary.

- Depends on SwiftExcelCore `0.6.0`.


## [0.22.0] - 2026-09-05

### Fixed

- **An absolute reference no longer reads as an empty cell.**

  `CellRef.reference` renders the `$` markers, and `Worksheet.value(at:)` used it as
  the dictionary key — but the store is keyed by the plain reference the file writes
  (`r="D66"`). So `$D$66` missed, silently, as `nil` rather than an error, and every
  absolute reference in every workbook read as blank.

  `$` says how a reference behaves when a formula is copied, not where it points.
  Lookups and writes now normalise the key in one place, `Worksheet.storageKey(for:)`.
  `DependencyGraph` had already learned this and strips markers of its own; the value
  lookup never did.

  Found by comparing a corpus workbook against Excel's own cached values: every
  `=D22/$D$66` in it answered `#DIV/0!` because the divisor came back nil. It was the
  whole of that workbook's `#DIV/0!` bucket.

  `apply(_:)` and `spill(_:over:)` had the same latent fault — a value written
  through an absolute reference would have been stored under a key nothing could read.

## [0.21.0] - 2026-09-05

### Fixed

- **A formula's cached error, boolean or date no longer vanishes on save.**

  Only numbers and text were written back, so a formula that evaluated to `#N/A`
  returned as a formula with no result at all. The reader had the matching hole: it
  ignored the cell's `t` attribute, so even a correctly written `#N/A` came back as
  the *text* "#N/A", and `TRUE` as the number 1 — values that merely look right and
  that nothing downstream would treat as an error or a boolean.

  Both halves are fixed. Cached errors write with `t="e"`, booleans with `t="b"`,
  text with `t="str"`, and the reader consults the attribute.

  Found by an integration test in SwiftExcelFunctions — a mis-sized array formula
  is supposed to carry `#N/A` in the cells its result cannot reach, and after a
  round trip it carried nothing. Neither package's own tests could have shown it,
  because each half was self-consistent.

## [0.20.0] - 2026-09-05

### Added

- **`Worksheet.arrayFormulas` is public**, as a new `ArrayFormula` struct.

  Recalculating a workbook needs it: something has to find which formulas fill a
  span before it can evaluate them and write the results back, and the sheet is the
  only thing that knows. It was internal, which made the loop unusable from outside
  the package — the last thing standing between the two halves of spilling and an
  actual round trip.

  A struct rather than the tuple it was, because this is public surface now and a
  struct can gain a field without breaking callers that destructure it.

## [0.19.0] - 2026-09-05

### Added

- **`Worksheet.apply(_:)`** — writes a set of evaluated values into their cells.

  The shape an evaluator's output actually arrives in: `FormulaEvaluator.spill` in
  SwiftExcelFunctions answers with one value per cell, and this applies it. Without
  it the two halves did not meet — one produced a dictionary, the other consumed a
  matrix, and every caller had to convert between them. Found by writing the
  integration test rather than by review.

  `spill(_:over:)` is now expressed through `apply`, so one rule governs how a
  written value meets a cell that already holds a formula.

## [0.18.0] - 2026-09-05

### Added

- **`Worksheet.spill(_:over:)`** — writes an evaluated result across a span.

  Reading and writing an array formula left one thing undone: the cells it fills
  have no values until something evaluates it. This writes them, reconciling the
  result's shape against the span's through `CellMatrix.spilled(toRows:columns:)`.

  A cell that already holds a formula keeps it and gains a cached value, which is
  how Excel stores a calculated array formula. A cell holding no formula simply
  receives the value, so the same call also serves a caller who wants a block of
  numbers written.

  The result is supplied rather than computed. This package does not evaluate
  anything and does not depend on the evaluator; `FormulaEvaluator.spill` in
  SwiftExcelFunctions produces a result, and this applies one. Neither package
  needs to know about the other.

### Changed

- Depends on SwiftExcelCore `0.5.0`.

## [0.17.0] - 2026-09-05

### Added

- **`Worksheet.writeArrayFormula(_:over:)`** — one formula filling a rectangle.

  The anchor is written with `t="array"` and a `ref` naming its span; every other
  cell in the span is written as an empty `<f/>`, which is how Excel stores it.
  Spans are sheet-level state alongside merged cells and the auto-filter, because
  that is what an array formula is: a statement about a rectangle. Keeping it out
  of the anchor's `CellValue` leaves that formula's AST exactly what the author
  wrote.

- `Worksheet.lastPopulatedCell`, the far corner of everything a sheet holds.
  Maintained on write rather than scanned on read, since it is asked once per range
  read during evaluation.

### Fixed

- **The `_ARRAY` marker no longer reaches the file.**

  0.16.0 taught the reader to mark array-formula members, but the writer knew
  nothing about it and serialized the marker as a formula. A workbook read and
  written back would have opened in Excel with `#NAME?` in every member — 224 cells
  in the workbook that prompted the change. Members now write as the empty `<f/>`
  they arrived as, keeping their cached values.

  Verified by round-tripping that workbook: 224 members in, 224 out, no marker in
  the file, `t="array"` present.

### Changed

- `WorkbookValueProvider` answers `lastPopulatedCell`, which is what lets
  SwiftExcelCore 0.4.0 read a whole-column reference without materializing a
  million cells. Depends on SwiftExcelCore `0.4.0`.

## [0.16.0] - 2026-09-05

### Fixed

- **Array-formula members no longer read as constants.**

  A legacy array formula is stored once, at the top-left cell of the range it
  fills, with a `ref` naming the span. Every other cell in that span carries an
  empty `<f/>` and its cached value:

  ```xml
  <c r="D55"><f t="array" ref="D55:D174">+TRANSPOSE(consol!H35:DW35)/1000</f><v>0</v></c>
  <c r="D56"><f ca="1"/><v>-0.5</v></c>
  ```

  The reader captured `t` but never acted on `"array"` and never read its `ref`,
  so the members fell through to their cached value — exactly the failure the
  shared-formula and data-table branches already guard against, and their comment
  already names: *"that would turn a computed cell into a constant silently."*
  One workbook in the measured corpus lost **224 cells** that way, each a computed
  cell presenting as an input.

  Members are now marked `_ARRAY(anchor, span)` — computed *by* the anchor rather
  than given a copy of its formula. That is the real dependency, since the formula
  evaluates once and fills the rectangle; copying it would claim each of 120 cells
  independently recomputes the whole array. The dependency graph picks the anchor
  up from the marker's first argument with no further work: reading the workbook
  above now gives D55 its 119 dependents.

  An empty `<f/>` outside every span is untouched.

## [0.15.0] - 2026-09-05

### Changed

- Depends on SwiftExcelCore `0.3.0`, in which `CellValue.array` carries a `CellMatrix`
  rather than a flat `[CellValue]`.

  Nothing here needed editing. The single site that touches the case is a bare
  `case .array:`, which matches regardless of payload — so this is a rebuild against a
  breaking upstream change, not an adoption of one. `Workbook`'s `CellValueProvider`
  conformance picks up the new shaped read from the protocol's default implementation.

### Breaking

- Transitively, through the re-exported SwiftExcelCore: callers that bind the payload of
  `CellValue.array` need updating. See SwiftExcelCore's 0.3.0 entry for why.

## [0.14.0] - 2026-09-04

**The parser reads what real workbooks contain.** Measured across 79 of them — teaching models, a
production credit model and a 104-sheet media model — formulas that fail to parse fall from
**292,437 to 17**, of 549,059. From 53% of the corpus to 0.003%.

### Added
- **Omitted arguments.** `IFERROR(B5/C5-1,)` and `ADDRESS(r, c, 1, , "Sheet")` parse, with the
  empty position becoming `FormulaAST.missing`. The comma marks the place because position decides
  which parameter is which. ~21,500 formulas.
- **Whole-column and whole-row ranges**, with and without `$`: `$E:$E`, `A:A`, `$2:$3`, `Comp!1:1`,
  `'Lease Revenue'!$2:$3`. They become ordinary ranges over Excel's grid, so no new AST case was
  needed. ~135,000 formulas.
- **Underscores and dots inside words.** `days_per_week`, `COVARIANCE.P`, and the `_xll.` and
  `_xlfn.` prefixes Excel writes for add-in and newer-than-the-format functions. ~116,000 formulas.
- **A percent suffix.** `L4+0.25%` — a scale on the number just read, not an operator.
- **An error literal after a sheet name.** `CB_DATA_!#REF!`.
- `FormulaToken.columnRef` and `.rowRef`, produced only for a `$`-marked word that names only a
  column or only a row.

### Changed
- **`DependencyGraph` no longer enumerates enormous ranges.** Above 4,096 cells a range is
  intersected with the cells that exist. This is not a cap but the better answer: `$B:$G` is a
  request for whatever is in those columns, not for 6,291,456 addresses, and the corpus writes such
  a range about 135,000 times. Below the limit nothing changed — `A1:A5` still names five cells
  whether or not they hold anything.
- Depends on **SwiftExcelCore 0.2.0** for `FormulaAST.missing`.

### Fixed
- `testMissingFunctionArgAfterComma` asserted that an omitted argument throws. It was wrong about
  Excel, and now asserts the parse.

### Notes
What remains unparsed is 17 formulas: 12 nesting `INDIRECT(ADDRESS(...))` inside `ISREF`/`INDEX`,
3 with a range whose endpoint is a function call, and 2 array literals `{10,20,30}`. Array
literals would need a new `FormulaAST` case for two formulas, which is not a trade worth making
today.

## [0.13.0] - 2026-09-04

**The function library moved to SwiftExcelFunctions.** This package is now syntax and storage:
lexer, parser, serializer, reader, writer, styles, and the dependency graph.

### Removed
- The 73 built-in Excel functions across the eight `Builtin*Functions` files.
- `FunctionRegistry`, `ExcelFunction`, `FormulaEvaluator`, `EvalError`.

They are in [SwiftExcelFunctions](https://github.com/jpurnell/SwiftExcelFunctions), which depends
on SwiftExcelCore and BusinessMath. A caller that evaluated formulas through this package adds
that dependency and imports it; a caller that reads and writes files needs no change.

**Not re-exported, unlike the 0.12.0 extraction.** That one moved types this package still
traffics in, so `import SwiftXLSX` had to keep seeing them. These leave outright: a file reader
has no business owning what `AVERAGE` means, and a re-export would preserve the old shape while
claiming the new one.

### Changed
- `FormulaParserIntegrationTests` moved to SwiftExcelFunctions. Its 49 cases parse a formula here
  and evaluate it there, so it belongs with the evaluator and takes a test-only dependency back on
  this package for the parser.

### Notes
- 722 tests here, 546 there. The 1,268 split with none lost.
- Verified before removing: nothing else in this package referenced them, SwiftZIP is a dependency
  of this package rather than a consumer, and BusinessMathExcel's references are all to
  BusinessMath's unrelated generic `FormulaEvaluator<Double>`.

## [0.12.0] - 2026-09-04

**The spreadsheet vocabulary moved to SwiftExcelCore.** `CellValue`, `CellRef`, `CellRange`,
`CellAddress`, `SheetReference`, `ExcelError`, `FormulaAST`, `NamedRange` and the
`CellValueProvider` protocol now live in a separate Foundation-only package, so a function library
and a file reader can share them without depending on each other.

**Source-compatible.** This package re-exports SwiftExcelCore with `@_exported`, so
`import SwiftXLSX` still sees every one of those types and no existing caller needs a second
import. Verified against a downstream consumer: BusinessMathExcel's 564 tests pass with no source
change.

### Changed
- Depends on **SwiftExcelCore 0.1.0**, pinned `exact:`.
- `WorkbookValueProvider` split into its own file. It was sharing one with the
  `CellValueProvider` protocol it conforms to; the protocol is the seam that lets a function
  library read cells without a workbook, and it moved, while the conformance needs a `Workbook`
  and stayed.

### Notes
- `EvalError` stayed. It is internal, and documented as evaluation's own error type "mapped to
  `ExcelError` at the boundary" — the function library's business rather than the vocabulary's. It
  will travel with the functions when those move to SwiftExcelFunctions.
- `CellValueWriteTests` is new, holding three cases lifted from `CellValueTests`: they write
  through a `Worksheet` and read the value back, which asserts what storage does rather than what
  the value type is.
- 1,268 tests passing; 170 more moved to SwiftExcelCore with the types they cover.

## [0.11.1] - 2026-09-03

### Fixed
- A `$` marker is not a different cell. `DependencyGraph` treated `$B$3` and `B3` as distinct
  nodes, so a graph over a sheet using absolute references split into disconnected pieces and
  under-reported both dependents and precedents.

Released rather than retagged: `v0.11.0` had already been consumed downstream, and moving a
published tag breaks SwiftPM's trust-on-first-use fingerprint for every consumer that recorded it.

## [0.11.0] - 2026-09-03

A dependency graph can be built over part of a workbook.

`DependencyGraph(workbook:)` answers the question a spreadsheet *evaluator* asks: in what order
must every cell be visited? For that, every cell belongs — labels included, and a
referenced-but-empty cell too, because you still have to visit it to learn it is zero.

A caller recovering a *model* from a sheet is asking something else: which quantities depend on
which. There a title in `A1` is not a node, and a reference to an empty cell is not an input.
Filtering the whole-workbook graph afterwards does not answer it, because by then the topological
order and the cycle set have already been computed over the unfiltered set. The scope has to be
given before the graph is built.

### Added
- `DependencyGraph(sheet:including:)` and `DependencyGraph(workbook:including:)`. A reference to a
  cell the scope excludes — on another sheet, or failing the filter — is dropped along with its
  edge, rather than pulling a foreign or empty cell in. Sheet scoping applies whether or not a
  content filter is given.
- `DependencyGraph.allCells` is now public. `evaluationOrder` is empty when the graph has a cycle,
  so without this there was no way to enumerate membership at all — which is the first thing a
  caller asks of a scoped graph.

### Fixed
- A `$` marker split a cell into several graph nodes. `CellRef` hashes its markers, so a formula
  reading `$C12` produced a phantom node beside the real `C12`, with the edges divided between
  them — and under a filter the marked form fell out of scope, so the edge was dropped entirely
  and the cell looked as though nothing read it.

  That is not a small error on real models: a mixed reference is how a rule fills across a row
  while holding one operand still, so the edges lost are exactly the ones tying every period back
  to its assumptions. Found on a teaching model whose four decision variables all appeared to be
  unread, because every formula reached them as `$C12`.

`DependencyGraph(workbook:)` is otherwise unchanged, and a test pins that: labels still counted,
every sheet still walked, referenced empty cells still nodes.

## [0.10.0] - 2026-09-03

A formula can be written with the value it last computed. The reader has always surfaced both —
the rule in `<f>` and the result in `<v>` — and the writer could only ever say the first, so a
`Workbook` built in code could not be made to look like one read from disk.

That matters most for tests of the reader's own shapes. A data table's body is cached numbers
under a single marker; a shared formula's dependents are cached values with empty `<f>` elements.
Anything exercising those had no way to build a fixture without a real file.

The third gap of this shape after 0.8.0 and 0.9.0: information the reader understood, with no way
for a caller to state it.

### Added
- `Worksheet.write(_:to:cached:style:)`: a formula and the value Excel last computed for it. The
  existing overload is unchanged and still writes no cached value.

## [0.9.0] - 2026-09-02

A cell's presentation survives the read. The reader has resolved each cell's style since it was
written — Excel's built-in number formats included, so `numFmtId="9"` arrives as `0%` — and then
stored it where no caller could reach it: `Worksheet.cells` is internal and `private(set)`, and
nothing else exposed a style.

The format is not decoration. It is often the only statement a workbook makes about what a number
*is*: `0.4` in a cell formatted `0%` is a margin, the same `0.4` formatted `"$"#,##0` is money,
and the label beside it may say neither.

### Added
- `Worksheet.style(at:)`: the `CellStyle` applied to a cell, or `nil` when the cell holds nothing.

## [0.8.0] - 2026-09-02

Named ranges survive the read. `xl/workbook.xml` has been parsed for defined names since the
reader was written, and the result was thrown away twice over — once at the parse call
(`let (sheetInfos, _) = ...`) and again in `Workbook.init(xlsxData:)`, which adopted only the
sheets. A formula referring to a named range therefore reached callers as
`FormulaAST.namedRange("Circ")` with nothing on the public API to look `Circ` up in, which makes
the reference unresolvable rather than merely inconvenient.

Real models lean on named ranges for exactly the values a reader most wants: switches, rates,
and the single cell a whole model keys off. The Wharton LBO practice model routes its
circularity toggle through one, and a consumer could read every formula in that workbook without
being able to say what any of them meant.

### Added
- `Workbook.namedRanges`: the file's names as a `NamedRangeCollection`. Empty for a workbook this
  library built, since the writer defines none.

No new type: `NamedRange`, `NamedRangeTarget`, `NameScope`, and `NamedRangeCollection` have been
here since 0.1.0 for the authoring side, and the read side now produces the same values the
write side consumes. A reader-only `DefinedName` would have been a second name for one idea.

A name's target is parsed into `.sheetCell` or `.sheetRange` where the file states a reference.
Excel permits any formula there, so anything else is kept verbatim as `.formula(.text(…))` —
a name whose target cannot be parsed is still a name, and what the file said beats a cell
invented for it. Scope comes from `localSheetId`, which is an index into the sheets rather than
a name; resolution is `NamedRangeCollection`'s, so a sheet-scoped name takes precedence over a
workbook-scoped one of the same spelling. Excel's own `_xlnm.` page-setup entries are kept
rather than filtered, leaving the caller to decide what to ignore.

## [0.7.0] - 2026-09-01

Formula cells written by Excel are now read as formulas. Until this release, a cell whose formula
was stored elsewhere in the file — which is how Excel stores most repeated formulas — was read as
the constant Excel had cached in it.

### Fixed
- **Shared formulas were silently read as constants.** Excel writes a repeated formula once, on
  its group's master cell, as `<f t="shared" ref="B2:B4" si="0">A2*2</f>`; every other member
  carries only `<f t="shared" si="0"/>` with no text, its formula being the master's with relative
  references shifted by the offset between them. `WorksheetParser` had no `t="shared"` handling,
  so those cells fell past the empty `<f>` to their cached `<v>` and became `.number`.

  On the Wharton LBO Practice Model this was **81 of 155 formula cells on one sheet** — computed
  cells posing as inputs, with no error and no warning. Substituting a cached result for a formula
  is the exact failure this library's consumers are built to avoid, and it was happening in the
  reader.

  Members met before their master are held and resolved when the sheet ends, so document order
  does not matter. A group whose master never appears is marked `_SHARED` rather than falling back
  to a value.
- **What-If data tables were silently read as constants**, by the same mechanism:
  `<f t="dataTable" ref="P6:T10" r1="D11" r2="D21"/>` is self-closing and carries no text. Now
  read as `_DATATABLE(span, input1, input2)`, preserving the span and input cells that identify
  the table.

### Added
- `SharedFormula.translate(_:rowDelta:columnDelta:)` — shifts relative references and pins
  absolute ones, the rule Excel applies when filling a formula. References shifted off the sheet
  become `#REF!`, matching Excel.
- `ForeignWorkbookReadTests` gains shared-formula and data-table coverage: translation across rows
  and columns, absolute references staying pinned, ranges translating as units, and the master
  keeping its own formula.

### Known gaps
- Percent literals do not lex: `=P5+2%` parses as `_RAW`. Eight cells on the Wharton model. Loud
  rather than silent, so the formula-cell invariant holds, but the formula is not usable.

## [0.6.0] - 2026-09-01

Reading a workbook this library did not write now works. Until this release it did
not, for any file Excel produced, and it failed by returning an empty workbook rather
than an error.

### Fixed
- **The reader could not open any workbook Excel writes.** `WorkbookReader` located the
  main document part with `type.contains("officeDocument")`. Several OOXML relationship
  types live under the `.../officeDocument/2006/relationships/` namespace, so that
  substring also matches `.../relationships/extended-properties` — which Excel lists
  *first* in `_rels/.rels`. The reader therefore selected `docProps/app.xml`, which is
  well-formed XML containing no `<sheet>` elements, and returned a workbook with **zero
  sheets and no error**. Now matched by exact type: only the main document part ends in
  `/officeDocument`.

  Every existing reader test round-tripped through this library's own writer, whose
  `_rels/.rels` happens to list the workbook relationship first, so the entire test
  suite passed against a reader that could not open a real spreadsheet. `Tests/
  SwiftXLSXTests/ForeignWorkbookReadTests.swift` closes that gap by assembling packages
  shaped the way Excel shapes them, rather than the way we do.
- Relationship targets are resolved rather than concatenated. A package-absolute target
  (`/xl/workbook.xml`) was appended to the workbook directory, producing `xl//xl/...`,
  which matches no ZIP entry; `.` and `..` segments were not collapsed at all. Both forms
  are legal OOXML. `WorkbookReader.resolvePart(_:relativeTo:)` now handles the three
  shapes a target can take.

### Added
- DocC catalogue (`Sources/SwiftXLSX/SwiftXLSX.docc`) curating all 44 public types
  into eight topic groups; declared as a target resource so SwiftPM stops reporting
  it as an unhandled file.

### Changed
- SwiftZIP dependency now requires `0.6.0`, a real published release. The manifest
  previously required `0.5.0`, a tag that has never existed: the revision
  `Package.resolved` had pinned under that version left SwiftZIP's history during a
  refactor, taking the tag with it, so resolution failed outright. It was first
  corrected to `0.3.0` (the only surviving tag, and sufficient — every SwiftZIP API
  used here is present in it), then raised to `0.6.0` once that release was cut.
  SwiftZIP skipped `0.4.0` and `0.5.0` on purpose so no version string is ever reused
  for different content.
- `WorkbookTests` reads archives with `SwiftZIP.ZIPReader` instead of spawning
  `/usr/bin/unzip` via `Process`. Removes the external binary dependency from the
  test suite and drops those tests from ~0.150s to ~0.010s.
- `LOG(number, base)` states its float comparison as `!base.isEqual(to: 1)` rather
  than `!=`. Behaviour is unchanged: only exactly 1.0 is rejected, matching Excel,
  which returns very large values for bases merely near 1.
- Doc-comment examples on 13 public symbols now compile. They previously referenced
  undefined values (`registry`, `wb`, `myProvider`, `myResolver`), returned `()` where
  a `CellValue` was required, or called the internal `FormulaParser.parseTokens`.
- README no longer claims "zero external dependencies"; it names the SwiftZIP
  dependency and states what is actually true (no C or system libraries, no shelling out).

### Fixed
- Force unwrap in `WorkbookTests.testWriteFormula` replaced with `XCTUnwrap`.
- `.quality-gate.yml` used two keys this gate version does not recognise
  (`checkers`, `exclude`), so the configuration was silently inert and five checkers
  never ran. `checkers` is now `enabledCheckers`; the `exclude: [disk-clean]` entry was
  removed because `disk-clean` is no longer a checker at all — it moved to the
  `quality-gate clean` subcommand.

## [0.5.0] - 2026-06-02

### Added
- Phase E: XLSX reader
  - `Workbook(contentsOf:)` and `Workbook(xlsxData:)` — parse existing .xlsx files
  - `Workbook.save()` — in-memory save returning Data
  - OOXML XML parsers for workbook, worksheets, shared strings, styles, relationships
  - Full round-trip fidelity: write → read → verify for values, formulas, styles, and layout
  - Style reconstruction from OOXML (fonts, fills, borders, number formats, alignment)
  - Layout feature reconstruction (freeze panes, merge cells, auto-filter, validation, row heights)

## [0.4.0] - 2026-06-02

### Changed
- Phase D: SwiftZIP dependency
  - Extracted ZIP reader/writer into standalone SwiftZIP package
  - SwiftXLSX now depends on SwiftZIP for ZIP operations
  - Removed internal ZIPWriter.swift

## [0.3.0] - 2026-06-02

### Added
- Phase C: Layout and interactivity
  - `Worksheet.mergeCells` — merge cell regions
  - `Worksheet.freezePanes` — freeze rows and columns
  - `Worksheet.setAutoFilter` — enable auto-filter dropdown headers
  - `Worksheet.setRowHeight` — custom row heights
  - `Worksheet.addValidation` — data validation with list, decimal, and integer constraints
  - `ValidationType` — enum for validation rule types
  - OOXML-compliant element ordering in worksheet XML

## [0.2.0] - 2026-06-02

### Changed
- Phase B: Rich styling (breaking change to `CellStyle`)
  - `CellStyle` rewritten as composed value type with `Font`, `Border`, `Alignment`, `NumberFormat`, `Fill`
  - Builder pattern: `.with(font:).with(border:)` returning new immutable values
  - `StyleSheet` rewritten to handle font/border/fill/alignment/number-format deduplication and full XML generation
  - `DesignBundle` — configurable default styling with SF Mono / SF Pro Display defaults
  - All existing preset names preserved (`.general`, `.header`, `.currency`, etc.)
  - New `.title` preset (18pt bold)

## [0.1.2] - 2026-06-02

### Added
- Phase A2: Formula parser (string to AST)
  - `FormulaLexer` — character-by-character tokenizer for Excel formula strings
  - `FormulaParser` — Pratt (precedence-climbing) parser producing `FormulaAST`
  - `FormulaToken` — rich token type with cell refs, errors, booleans classified at lex time
  - `FormulaParseError` — structured error with offset and formula context
  - Full round-trip: `serialize(parse(str)) == str` for all formula patterns
  - `Worksheet.writeFormula` upgraded from `_RAW` hack to real parsing with fallback
  - 119 new tests (72 lexer + 82 parser + 70 round-trip + 49 integration, some shared)

## [0.1.1] - 2026-06-02

### Added
- Phase A3: Formula evaluation engine
  - `FormulaEvaluator` — AST walker with Excel type coercion and error propagation
  - `FunctionRegistry` — CoW value type with case-insensitive lookup, user-extensible
  - 62 built-in Excel functions across 8 categories (Math, Stats, Financial, Logical, Text, Lookup, Date, Aggregation)
  - `DependencyGraph` — DAG builder with topological sort, cycle detection, impact analysis
  - `CellValueProvider` protocol and `WorkbookValueProvider` for cell lookups
  - `CellAddress` for fully-qualified sheet+cell references

## [0.1.0] - 2026-06-01

### Added
- Phase A1: Data model, AST, references, and serialization
  - `FormulaAST` — recursive expression tree for Excel formulas
  - `FormulaSerializer` — AST to Excel formula string with precedence-aware parenthesization
  - `CellRef`, `CellRange`, `SheetReference` — cell reference types with absolute/relative markers
  - `NamedRange`, `NamedRangeCollection`, `NameResolver` — Excel's variable system
  - `CellValue` — unified value type with formula caching
  - `ExcelError` — standard Excel error values
  - Pure-Swift ZIP writer (no Process dependency)
  - 17 convenience builders on FormulaAST for common functions
