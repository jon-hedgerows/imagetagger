# TASKS.md — Recursive directory mode for `tagimages.zsh`

Status: implemented — tasks 1–7 complete on branch `recurse-dirs`, verified
end-to-end against freshly reset `samples/` fixtures (29 checks). Task 8 is
proposed below, pending a decision. This work supersedes the old "reverse
alphabetical order" kludge (removed from README/SPEC in task 6).

## Confirmed requirements

1. When given a directory, process **all images under it, recursively**.
2. **Traversal order:** process one folder at a time — all image groups in the
   top folder first, then recurse into each subfolder (alphabetical order of
   subfolder names) and do the same there. I.e. depth-first, pre-order.
3. **Grouping:** images are grouped by *root* = filename excluding the
   extension, exact stem match. `xx_1.jpg` and `xx.jpg` are different roots
   and get their own sidecars (`xx_1.xmp`, `xx.xmp`).
4. **One file per group is processed.** Selection priority:
   - Tier 1: lossless-compressed or uncompressed images
   - Tier 2: lossy-compressed images (jpg, heic, …)
   - Tier 3: RAW files
   - Within a tier, alphabetical order by full filename wins.
5. **Image definition:** any file for which `file --brief --mime-type`
   reports `image/*`. Everything else (sidecars, `.gcd`, `.rrdata`,
   `.DS_Store`, directories, …) is ignored.
6. **Sidecar consolidation:** the sidecars of *all* variants in a group
   (`<variant>.xmp`, e.g. `DSCF1234.RAF.xmp`) are merged into the canonical
   `<root>.xmp` and then deleted. The canonical sidecar is kept and updated.
7. **Re-runs always regenerate tags.** No skipping of images that already have
   a canonical `<root>.xmp`.

## Assumptions (decided here; flag if wrong)

- **A1. Tier classification is extension-based** (MIME alone cannot distinguish
  compression). Proposed tier map — extend as needed:
  - Tier 1 (lossless/uncompressed): `png tif tiff bmp gif`
  - Tier 2 (lossy): `jpg jpeg jpe heic heif webp`
  - Tier 3 (raw): `raf dng cr2 cr3 nef arw orf rw2 rwl erf pef srw 3fr x3f iiq mos`
- **A2. Unknown extensions** on an `image/*` file sort *after* Tier 3 (lowest
  priority), tie-broken alphabetically. Rationale: an exotic format should not
  displace a known-better representation of the same root.
- **A3. Stem matching is exact** (case-sensitive). On macOS's default
  case-insensitive volumes, `DSCF1234.JPG` and `DSCF1234.jpg` cannot coexist,
  so this is only observable on case-sensitive volumes; behaviour there is
  still deterministic (both land in the same tier, alphabetical wins).
- **A4. Extension-less files** with an `image/*` MIME type are valid images;
  their root is the whole filename (`${filename:r}` yields the name unchanged),
  sidecar `<filename>.xmp`.
- **A5. Merge precedence between multiple variant sidecars** in one group:
  merge in alphabetical order of variant filename, each merge overwriting the
  previous, so the alphabetically-last variant wins for non-schema fields.
  (Schema fields — Title/Description/Subject/Quality/QualityNotes — are
  overwritten by the freshly generated write anyway, per SPEC §9.2.)
- **A6. Per-image failures do not abort the run.** An `fm` failure on one
  image is logged at `error` and the scan continues with the next group
  (matches current file-mode behaviour and SPEC §4.6).

## Tasks

### Task 1 — Refactor per-image processing into a function

Extract the body of the current `if [[ -f "$fullpath" ]]` branch of
`tagimages.zsh` into a function, e.g. `process_image <fullpath>`, containing
the MIME check, `fm respond` call, `SourceFile` injection, and the
write-to-sidecar step. Behaviour must be identical to today's file mode.
The sidecar-consolidation step (currently lines ~69–84) moves out of this
function into Task 4's group-level routine.

Acceptance:
- `zsh -n tagimages.zsh` clean.
- `./tagimages.zsh samples/DSCF1437.JPG` behaves exactly as before (creates
  `samples/DSCF1437.xmp`, consolidates `DSCF1437.JPG.xmp` if present).

### Task 2 — Image discovery and grouping

Add a routine that, given a directory, produces the list of image groups:
- Iterate non-directory entries of the directory.
- Run `file --brief --mime-type` on each; keep entries reporting `image/*`.
- Group kept files by stem (`${filename:r}`); within a group keep
  `(fullpath, extension)` for every variant.
- Sort groups alphabetically by root for deterministic processing order.

Acceptance:
- With `LOGLEVEL=debug`, running against `samples/2026/02/15/` lists group
  `20260215_DSCF0529` only — `.gcd`, `.JPG.xmp`, `.DS_Store` excluded — and
  the group contains both the `.JPG` and `.RAF` variants.

### Task 3 — Variant selection within a group

Implement the tier sort from requirement 4 / assumptions A1–A2: sort a group's
variants by `(tier, filename)` and pick the first. Tier lookup is on the
lowercased extension; unknown extensions get the lowest tier.

Acceptance (verify via debug log or a small test harness):
- `{DSCF1.JPG, DSCF1.RAF}` → picks `DSCF1.JPG`.
- `{DSCF1.RAF}` alone → picks `DSCF1.RAF`.
- `{DSCF1.PNG, DSCF1.JPG}` → picks `DSCF1.PNG` (lossless beats lossy).
- `{DSCF1.DNG, DSCF1.RAF}` → picks `DSCF1.DNG` (alphabetical within Tier 3).
- `{xx_1.JPG, xx.JPG}` → two independent groups; each processed, each gets its
  own sidecar.

### Task 4 — Group-level sidecar consolidation

For each group with root `R` and variants `V1..Vn` (the *actual* variant
filenames — do **not** glob `R.*.xmp`, which could collide with other files'
sidecars, e.g. a root named `R.B` or a stray `R.backup.xmp`):

- For each variant `Vi` that has a sidecar `Vi.xmp`:
  - If `R.xmp` does not yet exist: `mv -n Vi.xmp R.xmp` (first variant,
    alphabetically, establishes the canonical sidecar).
  - Else: merge with
    `exiftool -tagsfromfile Vi.xmp "-all:all<xmp:all" Vi.xmp R.xmp`
    and then `rm Vi.xmp`.
- Merge order is alphabetical by variant filename (assumption A5).

This replaces the current single-variant consolidation in file mode; file mode
delegates to the same routine by treating the one file's group as
`{thatfile}` (note: file mode can then only consolidate sidecars of files that
exist — unchanged limitation, but directory mode resolves SPEC §9.1).

Acceptance:
- Fixture `samples/DSCF1812` (`RAF` + `JPG` + `JPG.xmp`): after a run,
  `DSCF1812.JPG.xmp` is gone and its values were merged into `DSCF1812.xmp`.
- A hand-made case with both `DSCF1.RAF.xmp` and `DSCF1.JPG.xmp` ends with a
  single `DSCF1.xmp` and no variant sidecars.

### Task 5 — Directory traversal driver

Replace the `_log error "Directory not implemented"` stub with the real
driver:

```
process_dir(dir):
  groups = discover_and_group(dir)          # Task 2, sorted by root
  for each group:
    variant = select_variant(group)         # Task 3
    consolidate_sidecars(group)             # Task 4
    process_image(variant)                  # Task 1 (fm failure → log, continue)
  for each subdirectory (alphabetical, skip hidden):
    process_dir(subdirectory)
```

- Pre-order: the folder's own images are all processed before any subfolder.
- Hidden directories (dotfiles, e.g. `.git`) are not recursed into.
- `tagimages.zsh <dir>` exits 0 on success; existing exit codes unchanged
  (10 unusable argument, 127 missing deps, 69 FM licence not agreed).

Acceptance:
- `./tagimages.zsh samples/` processes every image group under `samples/`
  including `samples/2026/02/15/`, with debug logs showing pre-order
  traversal and one `fm` invocation per group.
- A directory containing only non-images completes with no `fm` calls, exit 0.

### Task 6 — Update README and SPEC

- README: delete the "Ordering when processing directories" kludge section
  and its TODO; replace with the new rules (grouping by root, tier priority,
  one file per group, all variant sidecars consolidated).
- SPEC: rewrite §2 (directory mode now implemented), §4.3 (group-level
  consolidation), §4.5 (real traversal + selection rules), §7 (interface
  summary), and §9.1 (single-variant limitation resolved for directory mode).
  Record the superseded reverse-alphabetical design as history, not current
  behaviour.

Acceptance: docs match the implemented behaviour; no reference to reverse
alphabetical ordering remains except as historical note.

### Task 7 — End-to-end test against fixtures

- `./reset-samples.zsh` to restore fixtures.
- Run `./tagimages.zsh samples/` and verify:
  - `DSCF1437` (RAF + JPG, no sidecars): JPG processed → `DSCF1437.xmp`
    created with the generated dc: Title/Description/Subject persisted
    (Quality/QualityNotes/SourceFile are not persisted — see defect D1).
  - `DSCF1812` (RAF + JPG + JPG.xmp): JPG processed, `JPG.xmp` merged and
    deleted, `DSCF1812.xmp` created.
  - `2026/02/15/20260215_DSCF0529`: `.gcd` and `.DS_Store` ignored; JPG
    processed; `JPG.xmp` consolidated.
  - `2026/11/01/20261101_DSCF2117`: `.rrdata` files ignored; JPG processed;
    `JPG.xmp` consolidated.
  - `sample.xmp` (stray sidecar, no image) ignored.
- Run a second time: tags are regenerated (requirement 7) and the run is
  still clean (no orphan variant sidecars, idempotent file set).
- File mode regression: `./tagimages.zsh samples/DSCF1437.JPG` still works.

Acceptance: all of the above pass; `git status` shows only `.xmp` sidecar
changes in `samples/` (no stray/backup files from exiftool — `-overwrite_original`
in effect).

## Defects discovered during task 7 (pre-existing, not fixed)

### D1 — `XMP:Quality`, `XMP:QualityNotes` and `SourceFile` are not persisted by the sidecar write

The write step (`printf … | exiftool -json=- …`, unchanged since the original
script) relies on `exiftool -json=-`, which imports the JSON as a *database
keyed by `SourceFile`*: exiftool finds the record whose `SourceFile` equals
the target file's path and writes that record's tags. Consequences, verified
against exiftool 13.66:

- `SourceFile` is the record key and is consumed by design — it is never
  written into the sidecar as a tag. (SPEC §4.4's old "provenance" claim was
  a misreading of this; corrected in SPEC §9.3.)
- `XMP:Quality` / `XMP:QualityNotes` are unknown XMP tags; exiftool refuses
  to write them ("doesn't exist or isn't writable") and `-json=-` drops them
  silently. Two of the five schema fields therefore never reach the sidecar.
- The `XMP-dc:*` fields (Title/Description/Subject) persist correctly
  (reported back by `exiftool -j` as `Title`/`Description`/`Subject` when
  reading a standalone sidecar).

This is pre-existing — the write step predates the directory-mode work and is
unchanged by it — and out of scope for tasks 1–7. A fix needs a decision on
which XMP namespace the custom Quality properties should live in (exiftool
cannot write namespace-less custom XMP), so it is tracked as proposed Task 8
below, pending that decision.

### Task 8 (proposed, not started) — persist Quality/QualityNotes in the sidecar

Options (needs a product decision on the XMP namespace/property names):

1. After the `-json=-` write, inject the Quality properties into the sidecar
   XML under a chosen namespace URI (a small XML post-processing step).
2. Register a custom namespace/group in an exiftool config so the Quality
   tags become writable (environment setup, not self-contained).
3. Drop Quality/QualityNotes from `imagetags.json` if nothing downstream
   consumes them (schema change).

Until then, task 7's sidecar-content checks verify the three dc: fields only.