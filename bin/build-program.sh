#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.d as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# If main.d builds, the program is built from a copy of main.d that imports
# the runner's program/worlds_stdio.d in place of std.stdio, so each print
# is sent with its line.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")

cd "$1" || exit 1

# -i also compiles the modules in the folder that main.d imports.
# -g lets an uncaught exception's stack trace name the lines of main.d.
# The program as the student wrote it is built first, so the compiler's
# errors and warnings describe the student's code.
dmd -i -g -of=program main.d || exit $?

# The copy is built in its own folder, so its stack traces name main.d too.
# Import declarations of std.stdio (except static imports, whose calls are
# qualified) name worlds_stdio instead. If the copy doesn't build, the plain
# program stays, and bin/run-program.sh doesn't announce stdout per line.
stdout_dir=.worlds-stdout
rm -rf "${stdout_dir}"
mkdir "${stdout_dir}" || exit 1
cp ./*.d "${stdout_dir}/"
sed -E '/(^|[^[:alnum:]_])import([^[:alnum:]_]|$)/{/static[[:space:]]+import/!s/(^|[^.[:alnum:]_])std\.stdio([^.[:alnum:]_]|$)/\1worlds_stdio\2/g}' \
    main.d > "${stdout_dir}/main.d"
if (cd "${stdout_dir}" && dmd -i -g -I"${runner_dir}/program" -of=program main.d > errors 2>&1); then
    mv "${stdout_dir}/program" program
    touch "${stdout_dir}/built"
fi
exit 0
