#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.d as its entry file

# Output:
# The compiler's output, error output and exit code.
# The built program is left in the folder as `program`.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\n' > "${INTEROP_CALLS}"
fi

cd "$1" || exit 1

# -i also compiles the modules in the folder that main.d imports.
# -g lets an uncaught exception's stack trace name the lines of main.d.
exec dmd -i -g -of=program main.d
