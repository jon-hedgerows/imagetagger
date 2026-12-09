#!/usr/bin/env zsh

# if we're passed a file, then update the corresponding xmp sidecar and stop
# if we're passed a directory, work it recursively
arg=$1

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

## check dependencies
# jq - part of macOS since macOS15
# fm - part of macOS since macOS27
# exiftool - brew install exiftool
deps=(jq fm exiftool)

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

LOGLEVEL=debug
scriptdir="${0:A:h}"
prompt="You are a photo file tagging assistant. Look at this image and complete the output schema based on the field descriptions."

fullpath="${arg:A}"

if [[ -f "$fullpath" ]] ; then
  dir="${fullpath:h}"
  filename="${fullpath:t}"
  ext="${filename:e:l}"
  root="${filename:r}"
  mimetype=$(file --brief --mime-type "$fullpath")
  sidecar="${root}.xmp"
  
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
  
  
else
  if [[ -d "$fullpath" ]] ; then
    # we have a directory, scan it
    true
    _log error "Directory not implemented"
    #TODO: Implement directory scanning
  else
    _log fatal "Neither a file nor a directory was provided."
    exit ${exit_argerror:-1}
  fi
fi
