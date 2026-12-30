#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.d as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.
# If it builds, the program is built from a copy of main.d with calls to
# the line tracer added, so it sends the lines that run and the values they set.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.executed_lines\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")

cd "$1" || exit 1

# -i also compiles the modules in the folder that main.d imports.
# -g lets an uncaught exception's stack trace name the lines of main.d.
# tools/instrument.d adds the calls to program/worlds_trace.d, keeping every
# line where it was. The copy is built in its own folder, so its stack traces
# name main.d too. It is linked with gold if the image has it, which links it
# about twice as fast as the default linker.
# tools/build.sh builds the instrumenter at image build. Without it, the program isn't traced.
# The traced copy is built first, as most programs build, so most builds
# compile once.
instrument="${runner_dir}/tools/bin/instrument"
trace_dir=.worlds-trace
linker=()
command -v ld.gold > /dev/null && linker=(-Xcc=-fuse-ld=gold)
rm -rf "${trace_dir}" .worlds-plain
if [ -x "${instrument}" ] && mkdir "${trace_dir}" && cp ./*.d "${trace_dir}/" \
    && "${instrument}" main.d > "${trace_dir}/main.d" \
    && (cd "${trace_dir}" && dmd -i -g -debug=worlds -I"${runner_dir}/program" -of=program main.d "${linker[@]}" > errors 2>&1); then
    mv "${trace_dir}/program" program
    touch "${trace_dir}/built"
    # The compiler's errors and warnings should describe the student's code,
    # so if the copy's build printed anything, the program as the student
    # wrote it is built too, and its output is shown in place of the copy's.
    if [ -s "${trace_dir}/errors" ]; then
        mkdir .worlds-plain && dmd -i -g -of=.worlds-plain/program main.d
        rm -rf .worlds-plain
    fi
    exit 0
fi

# If the copy doesn't build, the program as the student wrote it is built,
# so the compiler's errors and warnings describe the student's code. If it
# builds, the plain program stays, and bin/run-program.sh doesn't announce
# executed lines.
exec dmd -i -g -of=program main.d
