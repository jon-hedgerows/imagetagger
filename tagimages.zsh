#!/usr/bin/env zsh

# if we're passed a file, then update the corresponding xmp sidecar and stop
# if we're passed a directory, work it recursively
arg=$1

. $(whence lib_log)

LOGLEVEL=debug
scriptdir="${0:A:h}"
prompt="You are a photo file tagging assistant. Look at this image and complete the output schema based on the field descriptions."

if [[ -f "$arg" ]] ; then
  fullpath="${arg:A}"
  dir="${fullpath:h}"
  filename="${fullpath:t}"
  ext="${filename:e:l}"
  root="${filename:r}"
  mimetype=$(file --brief --mime-type "$fullpath")
  sidecar="${root}.xmp"
  
  _log trace "fullpath: $fullpath\ndir: $dir\nfilename: $filename\nroot: $root\nextension: $extension\nmime-type: $mimetype"
  case "$mimetype" in
    image/*)
      # we have an image, rely on macOS being able to read the format (this works for jpg, raf, png, tiff so far)
      # json=$(fm respond --model system --use-case content-tagging --schema "$scriptdir/imagetags.json" --image "$fullpath" "$prompt")
      json=$(fm respond --model system --schema "$scriptdir/imagetags.json" --image "$fullpath")
      if [[ "$?" = "0" ]]; then
        # we have an answer...
        json=$(printf "%s" "$json" | jq '.SourceFile = "'${dir}/${sidecar}'"')
        _log debug "$json"
        # consolidate xmp files if there are multiple
        if [[ -f "${fullpath}.xmp" && -f "${dir}/${sidecar}" ]] ; then
          # .jpg.xmp and .xmp exist, treat .jpg.xmp as the preferred, and merge both into .xmp
          # merge the more specific file (image.jpg.xmp) into the less specific (image.xmp)
          _log debug "Merging ${fullpath}.xmp into ${sidecar}"
          exiftool -tagsfromfile "${fullpath}.xmp" "-all:all<xmp:all" "${fullpath}.xmp" "${dir}/${sidecar}"
          # and delete image.jpg.xmp
          rm "${fullpath}.xmp"
        else if [[ -f "${fullpath}.xmp" ]] ; then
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
        _log fatal "Unable to generate descriptions and tags for $fullpath"
      fi
    ;;
    *)
      # not an image
      _log info "$fullpath is not an image, skipped"
    ;;
  esac
  
  
else if [[ -d "$dir" ]] ; then
    # we have a directory, scan it
    true
    _log fatal "Directory not implemented"
    #TODO: Implement directory scanning
  else
    _log fatal "Neither a file nor a directory was provided."
  fi
fi
