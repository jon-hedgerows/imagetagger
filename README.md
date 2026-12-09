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

If no .xmp file exists then the .???.xmp file is moved to .xmp before being updated. This means that processing the first image (.jpg or .raf) will create a .xmp, and later the values in the other will be merged in.

## Ordering when processing directories

Because I want the tags generated from the jpg to take precedence, each directory is processed in reverse alphabetical order so RAF files are processed before JPG. This is a kludge in that it is relying on the wrong thing to get the right order. This is weird, but works for me. If I ever end up with, say, DNG raw files, this logic breaks.

- TODO: work out how to process images where there are variants of the same thing, e.g. .RAF and .JPG, maybe even \_1.jpg and \_2.jpg etc.
