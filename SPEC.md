# tagimages.zsh — Reverse-Engineered Specification

Status: reconstructed from `tagimages.zsh` (commit 6d265fa), `README.md`, `imagetags.json`,
and companion scripts. Where the code and README disagree, or where the code has
apparent bugs, these are flagged in §8. Updated for the directory-mode
implementation (TASKS.md tasks 1–5): §2, §4.3, §4.5, §4.6, §7 and §9.1 describe
current behaviour; the reverse-alphabetical ordering design is obsolete.

## 1. Purpose

`tagimages.zsh` is a CLI that uses an on-device Large Language Model (Apple's
Foundation Models, via the `fm` CLI) to look at a photograph and write descriptive
metadata — title, description, keywords, and a quality assessment — into an XMP
sidecar file alongside the image. It also consolidates duplicate sidecar files
that other tools create for the same underlying photo.

## 2. Invocation

```zsh
tagimages.zsh '<path>'
```

- `<path>` is a single argument: either a file or a directory.
- **File mode** (implemented): process one image file and update its sidecar.
- **Directory mode** (implemented): process every image under the directory
  recursively — grouping, variant selection and traversal order in §4.5.

## 3. Dependencies

| Dependency                                    | Role                                                                                       | Contract used                                                                                                                                                                                                                                                   |
| --------------------------------------------- | ------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `zsh`                                         | Interpreter (`#!/usr/bin/env zsh`)                                                         | —                                                                                                                                                                                                                                                               |
| `lib_log` (sourced via `. $(whence lib_log)`) | Logging                                                                                    | Provides `_log <level> <message>`; levels `trace debug info warn error fatal`; honors `$LOGLEVEL` (script sets `LOGLEVEL=debug`)                                                                                                                                |
| `fm`                                          | Foundation Models CLI — `/usr/bin/fm`, ships with macOS 27 (the path did not exist before) | `fm respond --model system --schema <file> --image <file> "<prompt>"` → prints schema-conformant JSON to stdout, exit 0 on success. The older `--use-case content-tagging` flag is no longer passed. Also used as a precondition gate: `fm license` (see §4.6). |
| `jq`                                          | JSON manipulation                                                                          | Sets/overwrites `.SourceFile`; ships with macOS since macOS 15                                                                                                                                                                                                  |
| `exiftool`                                    | XMP/metadata read-write                                                                    | `-json=-` ingest; `-overwrite_original`; tag deletion; `-tagsfromfile` merge                                                                                                                                                                                    |
| `file`                                        | MIME type detection                                                                        | `file --brief --mime-type <file>`                                                                                                                                                                                                                               |
| macOS image decoders                          | Format support                                                                             | Relies on the OS being able to read the format; verified for jpg, RAF (Fujifilm RAW), png, tiff                                                                                                                                                                 |
| `imagetags.json`                              | Output schema                                                                              | JSON Schema, `additionalProperties: false`, all five fields required (see §4.2)                                                                                                                                                                                 |

The script verifies `jq`, `fm`, and `exiftool` are on PATH (via `whence -v`,
which reports missing commands as "name not found") before doing any work,
exiting 127 if any are missing. It then gates on the Foundation Models
license: `fm license` must report "You have already agreed to these terms",
else the script exits fatally with 127.

## 4. Functional requirements

### 4.1 File mode — happy path

For an argument that resolves to a regular file:

1. Resolve the absolute path (`${arg:A}`); derive directory, filename, root
   (filename without extension), and lowercased extension.
2. Detect MIME type with `file --brief --mime-type`.
3. If the MIME type matches `image/*`:
   a. Invoke `fm respond --model system --schema $scriptdir/imagetags.json
--image <fullpath> "$prompt"`.
   b. If `fm` fails (non-zero exit): log at `error` ("Unable to generate
   descriptions and tags for <file>") and stop (the script still exits 0).
   c. On success, take the returned JSON and set
   `SourceFile = "<dir>/<root>.xmp"` via path-safe `jq --arg` (i.e., the
   sidecar path the metadata will be written to).
4. If the MIME type is not an image: log at `info` that the file was skipped and stop.

### 4.2 Output schema (`imagetags.json`)

The model must return a JSON object with exactly these required string/array
fields (no additional properties):

| Field                | Type            | Semantics                                                                                               |
| -------------------- | --------------- | ------------------------------------------------------------------------------------------------------- |
| `XMP-dc:Title`       | string          | Short descriptive title                                                                                 |
| `XMP-dc:Description` | string          | One concise sentence describing the photo                                                               |
| `XMP-dc:Subject`     | array of string | 5–15 descriptive labels/keywords                                                                        |
| `XMP:Quality`        | array of string | `["ok"]` if no major defects, else ≥1 of: blurry, accidental, overexposed, underexposed, low-resolution |
| `XMP:QualityNotes`   | string          | Explanation of the Quality rating                                                                       |

(The script then appends `SourceFile`, a local-path field not in the schema,
before writing.)

### 4.3 Sidecar consolidation rules (group level)

Let `R` = the group root (§4.5), the group's variants be `V1..Vn` (e.g.
`DSCF1234.RAF`, `DSCF1234.JPG`), each variant's image-specific sidecar be
`Vi.xmp` (e.g. `DSCF1234.JPG.xmp`), and `S` = the canonical shared sidecar
(`<R>.xmp`, i.e. root + `.xmp`).

When a group is processed, `consolidate_sidecars` handles the variants in
alphabetical order of full path:

- **A variant has `Vi.xmp` and `S` does not yet exist:** move `Vi.xmp` to `S`
  (`mv -n`, no-clobber). The alphabetically-first such variant establishes the
  canonical sidecar.
- **A variant has `Vi.xmp` and `S` exists:** merge with
  `exiftool -tagsfromfile Vi.xmp "-all:all<xmp:all" Vi.xmp S`, so the variant's
  values overwrite `S`'s, then delete `Vi.xmp`. With several variant sidecars
  merged in this order, the alphabetically-last one wins for fields outside the
  generated schema.
- **No `Vi.xmp`:** nothing to do.
- If `S` already exists before the group is processed it is simply updated in
  place (and the generated write overwrites the schema fields anyway, §9.2).

Variant sidecar paths are derived from the actual variant filenames — never a
glob like `<R>.*.xmp`, which could collide with other files' sidecars (e.g. a
root named `R.B`, or a stray `R.backup.xmp`).

File mode treats the single file as a one-variant group (§9.1).

### 4.4 Metadata write

Write the JSON to `S` with:

```zsh
printf "%s\n" "$json" | exiftool -json=- -overwrite_original \
  -IPTC:ObjectName= -EXIF:ImageDescription= -IPTC:Caption-Abstract= \
  -XMP:Keywords= -IPTC:Keywords= -XMP-digiKam:TagsList= \
  -XMP-lr:hierarchicalSubject= -EXIF:XPTitle= -EXIF:XPComment= -EXIF:XPKeywords= \
  "$dir/$root.xmp"
```

Requirements encoded here:

1. **Clear stale captions/keywords first.** The empty-valued tag arguments wipe
   the fields other tools typically use for descriptions and keywords (IPTC
   ObjectName/Caption-Abstract/Keywords, EXIF ImageDescription/XPTitle/XPComment/XPKeywords,
   XMP Keywords, digiKam TagsList, Lightroom hierarchicalSubject) so the new
   AI-generated values are the single source of truth.
2. **Write the schema fields natively.** `exiftool -json=-` maps the JSON keys
   to XMP: `XMP-dc:Title`, `XMP-dc:Description`, `XMP-dc:Subject` (→ Dublin
   Core) persist. The custom `XMP:Quality` / `XMP:QualityNotes` are *dropped*
   by exiftool (unknown XMP tags are not writable) — see §9.3.
3. **In-place.** `-overwrite_original` — no `_original` backup files.
4. **Record matching.** `-json=-` imports the JSON as a database keyed by
   `SourceFile`: the script sets `SourceFile` to the sidecar path so exiftool
   finds the record for the target file. The key is consumed by exiftool and
   is *not* written into the sidecar — see §9.3.

### 4.5 Directory mode

`process_dir` walks the tree depth-first, pre-order:

1. **Discover and group** (`discover_groups`): list the directory's entries
   (non-recursive), keep those whose MIME type (via `file --brief --mime-type`)
   is `image/*`, and group them by root — the filename without its extension,
   exact stem match, so `xx_1.jpg` and `xx.jpg` are different roots. Groups
   are processed in alphabetical order of root.
2. **Select the variant** (`select_variant`): process exactly one file per
   group, by extension tier — 1: lossless-compressed or uncompressed (`png`,
   `tif`, `tiff`, `bmp`, `gif`); 2: lossy-compressed (`jpg`, `jpeg`, `jpe`,
   `heic`, `heif`, `webp`); 3: raw (`raf`, `dng`, `cr2`, `cr3`, `nef`, `arw`,
   `orf`, `rw2`, `rwl`, `erf`, `pef`, `srw`, `3fr`, `x3f`, `iiq`, `mos`);
   4: unknown extensions (lowest priority). Alphabetical within a tier. Note
   JPG is *not* privileged over other lossless formats.
3. **Consolidate and process**: `consolidate_sidecars` folds every variant
   sidecar of the group into `<root>.xmp` (§4.3), then `process_image` runs
   the §4.1–4.4 generate-and-write step on the chosen variant. An `fm`
   failure is logged at `error` and the scan continues with the next group.
4. **Recurse**: each subdirectory (alphabetical; hidden/dot directories are
   not matched by the glob) is processed the same way, after the folder's own
   groups.

The historical "reverse alphabetical order" kludge (process RAW before JPG so
JPG's generated values win via sidecar merging) is obsolete: the preferred
variant is now chosen explicitly in step 2.

`tagimages.zsh <dir>` exits 0 even when individual images fail.

### 4.6 Error handling and logging

- `LOGLEVEL=debug` is set for the script (overriding lib_log's `info` default),
  so trace-level path diagnostics and debug-level JSON/merge messages appear.
- Exit codes (defined at the top of the script): `0` success/skip; `10`
  unusable argument (`exit_argerror`, with `fatal` log); `69`
  `exit_fmlicencenotagreed` (reuses `fm license --status`'s exit code); `127`
  `exit_depsnotfound` for missing dependencies.
- Precondition gates run before any processing: missing `jq`/`fm`/`exiftool`
  (fatal, 127), then the FM license gate — `fm license --status` must succeed
  (fatal, 69).
- `fm` failure logs at `error`; processing continues with the next image or
  group and the script still exits 0.
- Non-image files are an `info`-level skip, not an error.

## 5. Non-functional requirements / constraints

- macOS-only in practice: depends on Apple Foundation Models via `fm`
  (`/usr/bin/fm`, ships with macOS 27), jq (ships with macOS since macOS 15),
  and macOS `file` behavior; the model step "relies on macOS being able to
  read the format".
- "Quick and dirty" tool: single positional argument, no flags, no options, no
  validation of `fm` output against the schema beyond `fm`'s own contract.
- Idempotent in intent: re-running updates/overwrites the sidecar and re-clears
  the legacy caption/keyword fields.

## 6. Companion artifacts

- `fm-respond.zsh` — one-off manual invocation of the same `fm respond` call
  (with an explicit prompt) for a single image; exploratory tool, not part of
  the pipeline.
- `reset-samples.zsh` — deletes `samples/` contents and re-extracts
  `samples.zip` (fixtures include `DSCF1437.RAF/JPG`, `DSCF1812.JPG/JPG.xmp/RAF`,
  `sample.xmp`, a `2026/` dir).
- `samples/` — test imagery including the multi-sidecar cases from §4.3.

## 7. External interface summary

```text
INPUT:  one image file path (file mode), or a directory (directory mode)
OUTPUT: per image group: <root>.xmp sidecar containing:
          XMP-dc:Title, XMP-dc:Description, XMP-dc:Subject[],
          XMP:Quality[], XMP:QualityNotes, SourceFile
        plus: legacy caption/keyword fields cleared;
        every variant sidecar <Vi>.xmp consolidated into <root>.xmp and removed
EXIT:   0    all groups processed; non-images skipped; fm failures logged
             (processing continues)
        10   unusable argument (fatal)
        69   Foundation Models license not agreed (fatal)
        127  missing dependency jq/fm/exiftool (fatal)
```

## 8. Defect resolution status (verified against commits d50fe94 and a324d74)

All items originally listed in §8 have been either fixed in the d50fe94 and
a324d74 refactor commits or reclassified as limitations / design notes (§9).
Each resolution was verified against the current code (a324d74, macOS 27.2.1).

| #   | Original defect                                 | Status      | Evidence                                                                                                        |
| --- | ----------------------------------------------- | ----------- | --------------------------------------------------------------------------------------------------------------- |
| 1   | Directory branch tests unset `$dir` (dead code) | Resolved    | Now `else` + `if [[ -d "$fullpath" ]]` (lines 97–98)                                                            |
| 2   | Trace log references undefined `$extension`     | Resolved    | Line 48 logs `$ext`                                                                                             |
| 3   | `prompt` defined but never passed               | Resolved    | Line 52 passes `"$prompt"` as trailing arg to `fm respond`                                                      |
| 4   | jq path injection via raw string splicing       | Resolved    | Line 55 uses `jq --arg s "${dir}/${sidecar}" '.SourceFile = $s'`                                                |
| 5   | Consolidation handles only one variant          | Limitation  | Reclassified — see §9.1                                                                                         |
| 6   | `else if ... fi` nesting hazard                 | Resolved    | Proper `else` + nested `if/fi` (lines 65–73, 97–106); `zsh -n` clean                                            |
| 7   | Merge vs. generated-write ordering              | Design note | Code unchanged; reclassified — see §9.2                                                                         |
| 8   | No dependency checks                            | Resolved    | Lines 15–32: `whence -v` check on `jq`/`fm`/`exiftool` plus an `fm license` agreement gate; exit 127 on failure |

### 8.1 Observations on the d50fe94 refactor — resolution status (verified against a324d74)

| #   | Observation                                                                                                  | Status    | Evidence                                                                                                                                                                                                                                                            |
| --- | ------------------------------------------------------------------------------------------------------------ | --------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1   | Missing-dependency diagnostic empty (plain `whence` prints no "not found" text, so the `grep` never matched) | Resolved  | Now `whence -v` (line 21), which prints "name not found"; verified the `grep` now matches                                                                                                                                                                           |
| 2   | `>&2` redirected only the first fatal log; second went to stdout                                             | Resolved  | Redirection removed (line 24); both messages go to stdout consistently                                                                                                                                                                                              |
| 3   | Dependency check validates name presence only; `/usr/bin/fm` assumed to be Finder                            | Withdrawn | Incorrect assumption: `/usr/bin/fm` did not exist before macOS 27, where it appears as the Foundation Models CLI (verified on macOS 27.2.1: `fm --help` → "Foundation Models CLI"). a324d74 additionally gates on FM terms agreement via `fm license` (lines 28–32) |
| 4   | Unused exit constants (`exit_startfail`, `exit_nocontainersystem`, `exit_nodocker`)                          | Resolved  | Removed; only `exit_argerror` (10) and `exit_depsnotfound` (127) remain                                                                                                                                                                                             |
| 5   | Comment "jq - part of macOS" called inaccurate                                                               | Withdrawn | Incorrect: macOS has shipped jq since macOS 15; the comment stands                                                                                                                                                                                                  |

Minor residual note: the license gate exits with `exit_depsnotfound` (127),
conflating "dependency missing" with "license not agreed" — cosmetic; a
dedicated exit code would be cleaner.

## 9. Limitations and design notes

### 9.1 Single-variant sidecar consolidation in file mode (former defect #5)

Directory mode consolidates every variant's sidecar when it processes a group
(§4.3), resolving the original limitation. File mode still treats the single
argument as a one-variant group: processing `DSCF1234.JPG` by itself leaves
`DSCF1234.RAF.xmp` untouched; that sidecar is consolidated the next time
directory mode reaches the group.

### 9.2 Merge vs. generated-write ordering (former defect #7)

The exiftool merge (§4.3) lets `I.xmp` values win over existing `S` values,
but the subsequent generated-JSON write overwrites all schema fields
(`XMP-dc:Title/Description/Subject`, `XMP:Quality`, `XMP:QualityNotes`)
anyway, so merged values survive only for fields outside the schema. This is
the intended authority ordering — freshly generated metadata wins — and is
recorded as a design note rather than a defect. (The Quality fields are in
fact never persisted by the write — see §9.3.)

### 9.3 Fields not persisted by the `-json=-` write (discovered during TASKS.md task 7)

`exiftool -json=-` imports the piped JSON as a database keyed by `SourceFile`
and writes only tags it knows how to write. Verified against exiftool 13.66:

- The `SourceFile` key selects the record for the target file and is consumed;
  it never appears in the sidecar (the former §4.4 "provenance" claim was a
  misreading of the mechanism).
- `XMP:Quality` / `XMP:QualityNotes` are unknown XMP tags; exiftool reports
  "doesn't exist or isn't writable" for them and `-json=-` drops them
  silently. Only `XMP-dc:Title/Description/Subject` persist.

Pre-existing behaviour of the unchanged write step; tracked as proposed
Task 8 / defect D1 in TASKS.md (a fix needs a namespace decision for the
custom Quality properties).
