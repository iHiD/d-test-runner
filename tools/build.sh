#!/usr/bin/env bash

# Synopsis:
# Build each tool in tools/ into tools/bin/, with DMD's own frontend as a library.

# Arguments:
# $1: the src folder of a DMD release, which holds dmd/dmd/parse.d and VERSION

# Example:
# ./tools/build.sh /opt/dlang/dmd-2.113.1/src

set -e
tools_dir=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
src="$1"

# Every method of DMD's parser is final. A copy with the `final:` line removed
# lets a tool subclass the parser and record where each statement starts and ends.
overlay="${tools_dir}/bin/overlay"
mkdir -p "${overlay}/dmd"
sed '/^  final:$/d' "${src}/dmd/dmd/parse.d" > "${overlay}/dmd/parse.d"

for tool in "${tools_dir}"/*.d; do
    name=$(basename "${tool}" .d)
    dmd -O -i -version=NoBackend -version=NoMain \
        -I"${overlay}" -I"${src}/dmd" -J"${src}" -J"${src}/dmd/dmd/res" \
        -od="${tools_dir}/bin/obj" -of="${tools_dir}/bin/${name}" "${tool}"
done
rm -r "${overlay}" "${tools_dir}/bin/obj"
