#!/usr/bin/env zsh

me=${0:A}
mydir=${0:h}

fm respond --model system --image $1 "You are a photo file naming assistant. look at this image and complete the output scheme based on the field descriptions." --schema $mydir/imagetags.json
