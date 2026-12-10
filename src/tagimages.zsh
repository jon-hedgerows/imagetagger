#!/usr/bin/env zsh
# imagetagger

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

# log levels are: trace debug info warn error fatal
: ${LOGLEVEL:=info}
scriptdir="${0:A:h}"
prompt="You are a photo file tagging assistant. Look at this image and complete the output schema based on the field descriptions."

# process_image <fullpath>
# If <fullpath> is an image, ask the Foundation Model for a title, description
# and tags, then write them to the canonical <root>.xmp sidecar alongside the
# image. Sidecar consolidation is the caller's job (see consolidate_sidecars).
process_image() {
  _log trace "process_image" "$@"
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
      json=$(fm respond --model system --schema "$scriptdir/tagimages-schema.json" --image "$fullpath" "$prompt")
      if [[ "$?" = "0" ]]; then
        # we have an answer...
        json=$(printf "%s" "$json" | jq --arg s "${dir}/${sidecar}" '.SourceFile = $s')
        _log debug "$json"
        local -a erasetags
        erasetags=(-IPTC:ObjectName= -EXIF:ImageDescription= -IPTC:Caption-Abstract= -XMP:Keywords= -IPTC:Keywords= -XMP-digiKam:TagsList= -XMP-lr:hierarchicalSubject= -EXIF:XPTitle= -EXIF:XPComment= -EXIF:XPKeywords=)
        local exiftoolout
        exiftoolout=$(printf "%s\n" "$json" | exiftool -json=- -overwrite_original "${erasetags[@]}" "$dir/$sidecar" 2>&1)
        _log debug 'exiftool: ' "${exiftoolout}"
        _log info "Processed ${fullpath} $(printf "%s" "$json" | jq -r '."XMP-dc:Title"')"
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
  _log trace "discover_groups" "$@"
  local dir="$1"
  local f mt stem
  typeset -gA IMAGE_GROUPS
  typeset -ga IMAGE_ROOTS
  IMAGE_GROUPS=()
  IMAGE_ROOTS=()
  for f in "$dir"/*(.N); do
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
  _log trace "select_variant" "$@"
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

# consolidate_sidecars <dir> <root> <variant>...
# For each variant that has an image-specific sidecar (<variant>.xmp), move or
# merge it into the canonical <dir>/<root>.xmp and remove the variant sidecar.
# Variants are handled in alphabetical order so the result is deterministic
# when several sidecars exist: the first establishes the canonical sidecar and
# later ones are merged into it (TASKS.md A5). Sidecar paths are derived from
# the actual variant filenames — never a glob like <root>.*.xmp, which could
# collide with other files' sidecars.
consolidate_sidecars() {
  _log trace "consolidate_sidecars" "$@"
  local dir="$1" root="$2"
  shift 2
  local -a variants=("$@")
  variants=("${(@o)variants}")
  local canonical="${dir}/${root}.xmp"
  local v
  for v in "${variants[@]}"; do
    [[ -f "${v}.xmp" ]] || continue
    if [[ ! -f "$canonical" ]]; then
      _log debug "Moving ${v}.xmp to $canonical"
      mv -n "${v}.xmp" "$canonical"
    else
      _log debug "Merging ${v}.xmp into $canonical"
      exiftool -tagsfromfile "${v}.xmp" "-all:all<xmp:all" "${v}.xmp" "$canonical"
      rm "${v}.xmp"
    fi
  done
}

# process_group <dir> <root> <variant>...
# Processes one image group: consolidates every variant's sidecar into the
# canonical <root>.xmp, then runs the Foundation Model on the preferred
# variant and writes the generated metadata. An fm failure is logged and
# does not abort the caller (TASKS.md A6).
process_group() {
  _log trace "process_group" "$@"
  local dir="$1" root="$2"
  shift 2
  local chosen
  chosen=$(select_variant "$@")
  _log debug "group $root: processing $chosen"
  consolidate_sidecars "$dir" "$root" "$@"
  process_image "$chosen"
}

# process_file <fullpath>
# File mode: treat the single file as a one-variant group, but only if it is
# actually an image (a non-image is skipped without touching sidecars).
process_file() {
  _log trace "process_file" "$@"
  local fullpath="$1"
  local mimetype
  mimetype=$(file --brief --mime-type "$fullpath")
  case "$mimetype" in
    image/*)
      process_group "${fullpath:h}" "${fullpath:t:r}" "$fullpath"
    ;;
    *)
      _log info "$fullpath is not an image, skipped"
    ;;
  esac
}

# process_dir <dir>
# Recursively process every image group under <dir>: this directory's own
# groups first (alphabetical by root), then each subdirectory (alphabetical;
# hidden directories are skipped by the glob). Depth-first, pre-order.
process_dir() {
  _log trace "process_dir" "$@"
  local dir="$1"
  discover_groups "$dir"
  local root
  for root in "${IMAGE_ROOTS[@]}"; do
    local -a variants=("${(f)IMAGE_GROUPS[$root]}")
    process_group "$dir" "$root" "${variants[@]}"
  done
  local sub
  for sub in "$dir"/*(/N); do
    process_dir "$sub"
  done
  return 0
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
    # noka: ZC1004 # we intend to exit here
    exit "${exit_depsnotfound:-1}"
  fi
  # dependency check - has the user agreed to the fm terms?
  if ! fm license --status >/dev/null ; then
    _log fatal "You need to agree to the terms of the foundation model licence, run 'sudo fm licence' to review and agree."
    # noka: ZC1004 # we intend to exit here
    exit "${exit_fmlicencenotagreed:-1}"
  fi
  
  local arg=$1
  local fullpath="${arg:A}"
  
  if [[ -f "$fullpath" ]] ; then
    process_file "$fullpath"
  else
    if [[ -d "$fullpath" ]] ; then
      # we have a directory, process it recursively
      process_dir "$fullpath"
    else
      _log fatal "Neither a file nor a directory was provided."
      # noka: ZC1004 # we intend to exit here
      exit ${exit_argerror:-1}
    fi
  fi
}

# when sourced with IMAGETAGGER_TEST=1 (e.g. by a unit test harness), define
# the functions above but do not run main
if [[ -z "${IMAGETAGGER_TEST:-}" ]]; then
  main "$@"
fi
