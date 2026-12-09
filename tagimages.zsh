#!/usr/bin/env zsh

# if we're passed a file, then update the corresponding xmp sidecar and stop
# if we're passed a directory, work it recursively

# exit values
# exit_ok=0
# exit_default_unknown=1
# fatal problem with arguments
exit_argerror=10
# reuse the same exit code as fm license --status
exit_fmlicencenotagreed=69
# fatal problem with dependencies
exit_depsnotfound=127

if [[ ! -x "$(whence lib_log)" ]]; then
  # noka: ZC1149
  printf "%s: ERROR Cannot find lib_log, logging will not work properly\n" "$(date -Iseconds)"
  _log() {
    printf "%s: %s %s" "$(date -Iseconds)" "${1:u}" "$2"
  }
fi
. $(whence lib_log)

LOGLEVEL=debug
scriptdir="${0:A:h}"
prompt="You are a photo file tagging assistant. Look at this image and complete the output schema based on the field descriptions."

# process_image <fullpath>
# If <fullpath> is an image, ask the Foundation Model for a title, description
# and tags, then write them to the canonical <root>.xmp sidecar alongside the
# image, consolidating any image-specific sidecar (e.g. DSCF1234.JPG.xmp)
# into it first.
process_image() {
  local fullpath="$1"
  local dir="${fullpath:h}"
  local filename="${fullpath:t}"
  local ext="${filename:e:l}"
  local root="${filename:r}"
  local sidecar="${root}.xmp"
  local mimetype
  local json

  mimetype=$(file --brief --mime-type "$fullpath")
  _log trace "fullpath: $fullpath\ndir: $dir\nfilename: $filename\nroot: $root\nextension: $ext\nmime-type: $mimetype"
  case "$mimetype" in
    image/*)
      # we have an image, rely on macOS being able to read the format (this works for jpg, raf, png, tiff so far)
      json=$(fm respond --model system --schema "$scriptdir/imagetags.json" --image "$fullpath" "$prompt")
      if [[ "$?" = "0" ]]; then
        # we have an answer...
        json=$(printf "%s" "$json" | jq --arg s "${dir}/${sidecar}" '.SourceFile = $s')
        _log debug "$json"
        # consolidate xmp files if there are multiple
        if [[ -f "${fullpath}.xmp" && -f "${dir}/${sidecar}" ]] ; then
          # .jpg.xmp and .xmp exist, treat .jpg.xmp as the preferred, and merge both into .xmp
          # merge the more specific file (image.jpg.xmp) into the less specific (image.xmp)
          _log debug "Merging ${fullpath}.xmp into ${sidecar}"
          exiftool -tagsfromfile "${fullpath}.xmp" "-all:all<xmp:all" "${fullpath}.xmp" "${dir}/${sidecar}"
          # and delete image.jpg.xmp
          rm "${fullpath}.xmp"
        else
          if [[ -f "${fullpath}.xmp" ]] ; then
            # image.jpg.xmp exists, but not image.xmp
            _log debug "Moving ${fullpath}.xmp to ${sidecar}"
            # move .jpg.xmp to .xmp
            mv -n "${fullpath}.xmp" "${dir}/${sidecar}"
          fi
          # whether the sidecar exists doesn't matter, we;re about to create or update it as needed
        fi
        printf "%s\n" "$json" | exiftool -json=- -overwrite_original \
        -IPTC:ObjectName= \
        -EXIF:ImageDescription= \
        -IPTC:Caption-Abstract= \
        -XMP:Keywords= \
        -IPTC:Keywords= \
        -XMP-digiKam:TagsList= \
        -XMP-lr:hierarchicalSubject= \
        -EXIF:XPTitle= \
        -EXIF:XPComment= \
        -EXIF:XPKeywords= \
        "$dir/$sidecar"
      else
        _log error "Unable to generate descriptions and tags for $fullpath"
      fi
    ;;
    *)
      # not an image
      _log info "$fullpath is not an image, skipped"
    ;;
  esac
}

# discover_groups <dir>
# Scans <dir> (non-recursive) for image files — anything whose MIME type is
# image/* — and groups them by root (filename without extension, so xx_1.jpg
# and xx.jpg are different roots). Sets the global associative array
# IMAGE_GROUPS (root -> newline-separated list of variant fullpaths) and the
# global array IMAGE_ROOTS (roots, sorted alphabetically).
# Call directly, not in a command substitution, so the globals survive.
discover_groups() {
  local dir="$1"
  local f mt stem
  typeset -gA IMAGE_GROUPS
  typeset -ga IMAGE_ROOTS
  IMAGE_GROUPS=()
  IMAGE_ROOTS=()
  for f in "$dir"/*(N); do
    [[ -f "$f" ]] || continue
    mt=$(file --brief --mime-type "$f")
    [[ "$mt" == image/* ]] || continue
    stem="${f:t:r}"
    if [[ -n "${IMAGE_GROUPS[$stem]:-}" ]]; then
      IMAGE_GROUPS[$stem]+=$'\n'
      IMAGE_GROUPS[$stem]+="$f"
    else
      IMAGE_GROUPS[$stem]="$f"
    fi
  done
  local -a roots=(${(k)IMAGE_GROUPS})
  IMAGE_ROOTS=(${(o)roots})
}

# _tier_for_ext <extension>
# Priority tier for an image extension — lower sorts first (TASKS.md A1/A2):
#   1 = lossless-compressed or uncompressed
#   2 = lossy-compressed
#   3 = raw
#   4 = unknown (lowest priority)
_tier_for_ext() {
  case "$1" in
    png|tif|tiff|bmp|gif) echo 1 ;;
    jpg|jpeg|jpe|heic|heif|webp) echo 2 ;;
    raf|dng|cr2|cr3|nef|arw|orf|rw2|rwl|erf|pef|srw|3fr|x3f|iiq|mos) echo 3 ;;
    *) echo 4 ;;
  esac
}

# select_variant <variant>...
# Echoes the variant to process for a group: the lowest tier (see
# _tier_for_ext), ties broken alphabetically by full path (all variants in a
# group share a directory, so this is alphabetical by filename).
select_variant() {
  local -a keys=()
  local v ext tier
  for v in "$@"; do
    ext="${v:e:l}"
    tier=$(_tier_for_ext "$ext")
    keys+=("${tier}"$'\t'"${v}")
  done
  keys=("${(@o)keys}")
  # strip the one-digit tier and tab prefix
  print -r -- "${keys[1]:2}"
}

main() {
  ## check dependencies
  # jq - part of macOS since macOS15
  # fm - part of macOS since macOS27
  # exiftool - brew install exiftool
  local -a deps=(jq fm exiftool)

  local depsfound
  depsfound=$(whence -v "${deps[@]}")
  if [[ ! "$?" -eq 0 ]] ; then
    # not all deps found
    _log fatal "Error: dependencies missing:\n"
    _log fatal $(printf "%s" "${depsfound}" | grep "not found")
    exit "${exit_depsnotfound:-1}"
  fi
  # dependency check - has the user agreed to the fm terms?
  if ! fm license --status >/dev/null ; then
    _log fatal "You need to agree to the terms of the foundation model licence, run 'sudo fm licence' to review and agree."
    exit "${exit_fmlicencenotagreed:-1}"
  fi

  local arg=$1
  local fullpath="${arg:A}"

  if [[ -f "$fullpath" ]] ; then
    process_image "$fullpath"
  else
    if [[ -d "$fullpath" ]] ; then
      # we have a directory, scan it
      # TASKS.md task 2 stepping stone: log the image groups that would be
      # processed; the traversal itself lands in task 5
      discover_groups "$fullpath"
      local root
      for root in "${IMAGE_ROOTS[@]}"; do
        local -a variants=("${(f)IMAGE_GROUPS[$root]}")
        _log debug "group $root: ${variants[*]}"
      done
      _log error "Directory not implemented"
      #TODO: Implement directory scanning
    else
      _log fatal "Neither a file nor a directory was provided."
      exit ${exit_argerror:-1}
    fi
  fi
}

# when sourced with IMAGETAGGER_TEST=1 (e.g. by a unit test harness), define
# the functions above but do not run main
if [[ -z "${IMAGETAGGER_TEST:-}" ]]; then
  main "$@"
fi