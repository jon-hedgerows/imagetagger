# tagimages.zsh

A quick and dirty image tagger, using Apple's Foundation Model to generate a title, description, and tags.

## clean up logic for multiple sidecars

This also cleans up multiple XMP sidecar files...

For a given (set of) image(s), you may have something like...

DSCF1234.RAF
DSCF1234.JPG

and both of these relate to the same image, so should share descriptions and tags.

so the preferred sidecar file is

DSCF1234.XMP

However from other tooling you may end up with one or more of these...

DSCF1234.RAF.XMP
DSCF1234.JPG.XMP
DSCF1234.XMP

The .raf.xmp or .jpg.xmp files are merged into .xmp, with the .jpg.xmp/.raf.xmp values taking precedence. New title/description/tags are written into the .xmp

If no .xmp file exists then the alphabetically-first variant sidecar is moved to .xmp before being updated, and any other variant sidecars are merged into it and then deleted. All of a group's variant sidecars are consolidated when the group is processed; values merged later win for fields outside the generated schema.

## How directories are processed

Given a directory, every image under it is processed recursively:

- Images are grouped by *root* — the filename without its extension — so
  `DSCF1234.RAF` and `DSCF1234.JPG` are one group, while `xx_1.jpg` and
  `xx.jpg` are two groups, each with its own sidecar.
- An image is any file whose MIME type is `image/*`. Only one file per group
  is processed, chosen by format priority: lossless-compressed or uncompressed
  (png, tiff, …) beats lossy-compressed (jpg, heic, …) beats raw (raf, dng,
  …), alphabetical within each tier.
- Folders are processed depth-first: the folder's own images first, then each
  subfolder in alphabetical order. Hidden (dot) folders are skipped.
- All of a group's variant sidecars are consolidated into the canonical
  `.xmp` (see above), and re-running always regenerates the tags.

This replaces the old "reverse alphabetical order" kludge, which processed
each directory in reverse order so RAF files ran before JPG and the JPG's
generated values would win via sidecar merging. The preferred variant is now
chosen explicitly instead, and it is not necessarily the JPG: a lossless PNG
of the same shot beats both.
