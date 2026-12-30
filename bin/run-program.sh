#!/usr/bin/env bash

# Synopsis:
# Run the program in a folder once, after bin/build-program.sh has built it.

# Arguments:
# $1: path to the folder that holds the program

# Environment:
# INTEROP_CALLS and INTEROP_REPLIES are the paths of two named pipes, set by the caller.
# The program inherits them, and its library uses them to talk to the caller.

# Output:
# The program's output, error output and exit code.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh path/to/program/folder/" >&2
    exit 1
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    features='programs.stdout'
    # bin/build-program.sh leaves the plain program when the copies that send prints and lines don't build.
    if [ -e "$1/.worlds-trace/built" ]; then
        features="${features}\tprograms.stdout_per_line\tprograms.executed_lines"
    elif [ -e "$1/.worlds-stdout/built" ]; then
        features="${features}\tprograms.stdout_per_line"
    fi
    printf "@launched\t${features}\tprograms.structured_errors\n" >&9
fi

cd "$1" || exit 1

if [ ! -x program ]; then
    echo "$1 has no built program. Run bin/build-program.sh first." >&2
    exit 1
fi

exec ./program
