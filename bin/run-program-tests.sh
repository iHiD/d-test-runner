#!/usr/bin/env bash

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by building the programs in
# program-tests/ and running them with a stand-in for the caller on the other
# end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

exit_code=0
work_dir=$(mktemp -d)

# Copies a program's folder to a place the build can write to, and builds it.
# $1: program folder
build_program() {
    rm -rf "${work_dir}/program"
    cp -r "$1" "${work_dir}/program"
    bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
    build_exit_code=$?
}

# Runs the built program, records each line it sends, and answers each one with the given reply.
# $1: reply to each call
run_program() {
    rm -f "${work_dir}/calls" "${work_dir}/replies"
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${work_dir}/program" > "${work_dir}/output" 2>&1 &
    program=$!

    # A program that never opens the pipes would leave these opens waiting, so they run in the background.
    (
        exec 3< "${work_dir}/calls" 4> "${work_dir}/replies"
        while IFS= read -r call <&3; do
            echo "${call}" >> "${work_dir}/received"
            case "${call}" in @*) continue ;; esac
            case "${call}" in
                program_started*) printf 'ok\n' >&4 ;;
                *) printf '%b\n' "$1" >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    kill "${caller}" 2> /dev/null
    wait "${caller}" 2> /dev/null
}

check() {
    if [ "$2" != "$3" ]; then
        echo "$1: expected '$3', got '$2'"
        exit_code=1
    fi
}

echo "maze: one build, then three runs of it"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build-output")" ""
# The runs below would fail if they built the program again.
rm "${work_dir}/program/main.d"

echo "maze: comparing the calls to expected_calls.txt"
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/maze/expected_calls.txt || exit_code=1
check "maze: exit code" "${program_exit_code}" 0
check "maze: output" "$(cat "${work_dir}/output")" "Finished"

echo "maze: a failed call stops the program"
run_program 'error\tYou walked into a wall'
check "maze, failed call: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.executed_lines,program_started 0,@line_started 6,move 6,"
check "maze, failed call: exit code" "${program_exit_code}" 1

echo "maze: a done reply ends the program"
run_program 'done'
check "maze, done: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.executed_lines,program_started 0,@line_started 6,move 6,"
check "maze, done: exit code" "${program_exit_code}" 0

echo "does-not-compile: the compiler's error and exit code come back from the build"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
grep -q -F "main.d(3): Error:" "${work_dir}/build-output" || {
    echo "does-not-compile: the build's output has no compile error for line 3"
    cat "${work_dir}/build-output"
    exit_code=1
}

echo "does-not-compile: a program that wasn't built doesn't run"
run_program 'ok'
check "does-not-compile: exit code" "${program_exit_code}" 1
grep -q "Run bin/build-program.sh first" "${work_dir}/output" || {
    echo "does-not-compile: the output doesn't say that the program wasn't built"
    exit_code=1
}

echo "variables: the traced program sends the lines that run and the values they set"
build_program program-tests/variables
check "variables: build exit code" "${build_exit_code}" 0
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/variables/expected_calls.txt || exit_code=1

echo "many-lines: the tracer stops after 10,000 lines"
build_program program-tests/many-lines
run_program 'ok'
check "many-lines: lines" "$(grep -c '^@line_started' "${work_dir}/received")" 10000
check "many-lines: stopped" "$(grep '^@lines_stopped' "${work_dir}/received")" "$(printf '@lines_stopped\t7')"
check "many-lines: last call" "$(tail -1 "${work_dir}/received")" "$(printf 'turn_left\t8')"

echo "does-not-trace: a program whose traced copy doesn't build runs untraced"
build_program program-tests/does-not-trace
check "does-not-trace: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "does-not-trace: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout,program_started 0,move 8,"

echo "deprecation: the build shows the compiler's messages about main.d as the student wrote it"
build_program program-tests/deprecation
check "deprecation: build exit code" "${build_exit_code}" 0
diff "${work_dir}/build-output" program-tests/deprecation/expected_output.txt || exit_code=1
run_program 'ok'
check "deprecation: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.executed_lines,program_started 0,@line_started 11,@variable_changed 11 steps 1,@line_started 12,@line_started 6,move 6,"

rm -r "${work_dir}"
exit ${exit_code}
