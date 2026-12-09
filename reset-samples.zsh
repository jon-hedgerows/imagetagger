#!/usr/bin/env zsh

scriptdir="${0:A:h}"
samplesdir=${scriptdir}/samples
find "${samplesdir}" -maxdepth 4 -type f -delete
unzip "${scriptdir}/samples.zip" -d "${scriptdir}"
