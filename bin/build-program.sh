#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.d as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# If the program doesn't compile, the build also sends @error_raised on the
# calls pipe for each of the compiler's errors.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.structured_errors\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")

cd "$1" || exit 1

# -i also compiles the modules in the folder that main.d imports.
# -g lets an uncaught exception's stack trace name the lines of main.d.
# program/worlds_errors.d takes over the call to _d_run_main, so it can send
# an uncaught exception as @error_raised. The image compiles it once, into
# tools/bin/worlds_errors.o, so each build only links it.
errors_module=("${runner_dir}/tools/bin/worlds_errors.o" -L--wrap=_d_run_main)
[ -f "${errors_module[0]}" ] || errors_module[0]="${runner_dir}/program/worlds_errors.d"
output=$(dmd -i -g -of=program main.d "${errors_module[@]}" 2>&1)
status=$?
[ -n "${output}" ] && printf '%s\n' "${output}"
if [ "${status}" -eq 0 ] || [ -z "${INTEROP_CALLS:-}" ]; then
    exit "${status}"
fi

# The compiler is run again with -vcolumns, so each error names its column,
# and the build's own output stays as the student would see it. An error from
# the linker only shows in the first run, so if the second finds no error,
# the events come from the first run's output.
# If DMD's parser can't parse main.d, the kind is syntax.
# tools/build.sh builds the parser at image build. Without it, every error is a compile error.
kind=compile
syntax_check="${runner_dir}/tools/bin/syntax_check"
if [ -x "${syntax_check}" ] && ! "${syntax_check}" main.d; then
    kind=syntax
fi
events=$(dmd -i -o- -vcolumns main.d "${runner_dir}/program/worlds_errors.d" 2>&1 \
    | awk -v kind="${kind}" -f "${runner_dir}/bin/compile-errors.awk")
if [ -z "${events}" ]; then
    events=$(printf '%s\n' "${output}" | awk -v kind="${kind}" -f "${runner_dir}/bin/compile-errors.awk")
fi
[ -n "${events}" ] && printf '%s\n' "${events}" >> "${INTEROP_CALLS}"
exit "${status}"
