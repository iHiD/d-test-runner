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
# If main.d builds, the program is built from a copy of main.d that imports
# the runner's program/worlds_stdio.d in place of std.stdio, so each print is
# sent with its line, and that has calls to the line tracer added, so it sends
# the lines that run and the values they set.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.stdout_per_line\tprograms.executed_lines\tprograms.structured_errors\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")

# Builds a copy of main.d that sends prints, or prints and lines, in its own
# folder, so its stack traces name main.d too. Import declarations of
# std.stdio (except static imports, whose calls are qualified) name
# worlds_stdio instead. For the traced copy, tools/instrument.d then adds the
# calls to program/worlds_trace.d, keeping every line where it was.
# tools/build.sh builds the instrumenter at image build. Without it, the program isn't traced.
# The copy is linked with gold if the image has it, which links it about
# twice as fast as the default linker.
# $1: .worlds-trace or .worlds-stdout
build_copy() {
    local dir="$1"
    local instrument="${runner_dir}/tools/bin/instrument"
    local linker=()
    command -v ld.gold > /dev/null && linker=(-Xcc=-fuse-ld=gold)
    rm -rf "${dir}"
    mkdir "${dir}" || return
    cp ./*.d "${dir}/"
    sed -E '/(^|[^[:alnum:]_])import([^[:alnum:]_]|$)/{/static[[:space:]]+import/!s/(^|[^.[:alnum:]_])std\.stdio([^.[:alnum:]_]|$)/\1worlds_stdio\2/g}' \
        main.d > "${dir}/main.d"
    if [ "${dir}" = .worlds-trace ]; then
        [ -x "${instrument}" ] && "${instrument}" "${dir}/main.d" > "${dir}/traced.d" \
            && mv "${dir}/traced.d" "${dir}/main.d" || return
    fi
    (cd "${dir}" && dmd -i -g -debug=worlds -I"${runner_dir}/program" -of=program main.d "${errors_module[@]}" "${linker[@]}" > errors 2>&1) || return
    mv "${dir}/program" program
    touch "${dir}/built"
}

cd "$1" || exit 1

# -i also compiles the modules in the folder that main.d imports.
# -g lets an uncaught exception's stack trace name the lines of main.d.
# program/worlds_errors.d takes over the call to _d_run_main, so it can send
# an uncaught exception as @error_raised. The image compiles it once, into
# tools/bin/worlds_errors.o, so each build only links it.
errors_module=("${runner_dir}/tools/bin/worlds_errors.o" -L--wrap=_d_run_main)
[ -f "${errors_module[0]}" ] || errors_module[0]="${runner_dir}/program/worlds_errors.d"

# The traced copy is built first, as most programs build, so most builds
# compile once. bin/run-program.sh announces what was built.
# The compiler's errors and warnings should describe the student's code, so
# if the traced copy's build printed anything, the program as the student
# wrote it is built too, and its output is shown in place of the copy's.
rm -rf .worlds-trace .worlds-stdout .worlds-plain
if build_copy .worlds-trace; then
    if [ -s .worlds-trace/errors ]; then
        mkdir .worlds-plain && dmd -i -g -of=.worlds-plain/program main.d "${errors_module[@]}" 2>&1
        rm -rf .worlds-plain
    fi
    exit 0
fi

# If the traced copy doesn't build, the program as the student wrote it is
# built, and its errors and warnings are shown. If it builds, a copy with
# only the prints is tried. If that doesn't build either, the plain program stays.
output=$(dmd -i -g -of=program main.d "${errors_module[@]}" 2>&1)
status=$?
[ -n "${output}" ] && printf '%s\n' "${output}"
if [ "${status}" -eq 0 ]; then
    build_copy .worlds-stdout
    exit 0
fi
[ -z "${INTEROP_CALLS:-}" ] && exit "${status}"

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
