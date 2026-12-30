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
# The events that the build sends go to build-events.
# $1: program folder
build_program() {
    rm -rf "${work_dir}/program"
    cp -r "$1" "${work_dir}/program"
    INTEROP_CALLS="${work_dir}/build-events" bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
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
check "maze: output" "$(cat "${work_dir}/output")" ""

echo "maze: a failed call stops the program"
run_program 'error\tYou walked into a wall'
check "maze, failed call: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.stdout_per_line programs.executed_lines programs.structured_errors,program_started 0,@line_started 6,move 6,"
check "maze, failed call: exit code" "${program_exit_code}" 1

echo "maze: a done reply ends the program"
run_program 'done'
check "maze, done: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.stdout_per_line programs.executed_lines programs.structured_errors,program_started 0,@line_started 6,move 6,"
check "maze, done: exit code" "${program_exit_code}" 0

echo "does-not-compile: the compiler's error and exit code come back from the build"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
grep -q -F "main.d(3): Error:" "${work_dir}/build-output" || {
    echo "does-not-compile: the build's output has no compile error for line 3"
    cat "${work_dir}/build-output"
    exit_code=1
}

check "does-not-compile: events" "$(grep '^@' "${work_dir}/build-events")" "$(printf '@launched\tprograms.stdout\tprograms.stdout_per_line\tprograms.executed_lines\tprograms.structured_errors\n@error_raised\tcompile\t3\t\tcannot implicitly convert expression `"two"` of type `string` to `int`\tfile\tmain.d\tstart_column\t17\traw\tmain.d(3,17): Error: cannot implicitly convert expression `"two"` of type `string` to `int`\\n    int steps = "two";\\n                ^')"

echo "does-not-compile: a program that wasn't built doesn't run"
run_program 'ok'
check "does-not-compile: exit code" "${program_exit_code}" 1
grep -q "Run bin/build-program.sh first" "${work_dir}/output" || {
    echo "does-not-compile: the output doesn't say that the program wasn't built"
    exit_code=1
}

echo "syntax-error: the build sends the first error, as a syntax error"
build_program program-tests/syntax-error
check "syntax-error: build exit code" "${build_exit_code}" 1
check "syntax-error: events" "$(grep -c '^@error_raised' "${work_dir}/build-events")" 1
check "syntax-error: event" "$(grep '^@error_raised' "${work_dir}/build-events" | cut -f 1-7)" "$(printf '@error_raised\tsyntax\t6\t\tfound `turnLeft` when expecting `;` following expression\tfile\tmain.d')"

echo "uncaught-exception: the program sends the exception and its places in main.d"
build_program program-tests/uncaught-exception
check "uncaught-exception: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "uncaught-exception: exit code" "${program_exit_code}" 1
check "uncaught-exception: calls" "$(grep -v '^@line_started\|^@variable_changed' "${work_dir}/received")" "$(printf '@launched\tprograms.stdout\tprograms.stdout_per_line\tprograms.executed_lines\tprograms.structured_errors\nprogram_started\t0\nmove\t11\n@error_raised\truntime\t6\tcore.exception.ArrayIndexError\tindex [12] is out of bounds for array of length 2\tfile\tmain.d\n@error_frame_added\t6\tmain.d\twalk\n@error_frame_added\t14\tmain.d\tmain')"
grep -q "^core.exception.ArrayIndexError@main.d(6)" "${work_dir}/output" || {
    echo "uncaught-exception: the output doesn't have druntime's report"
    exit_code=1
}

echo "null-reference: a read through null is sent as a NullPointerError"
build_program program-tests/null-reference
run_program 'ok'
check "null-reference: exit code" "${program_exit_code}" 1
check "null-reference: events" "$(grep '^@error' "${work_dir}/received")" "$(printf '@error_raised\truntime\t7\tcore.exception.NullPointerError\tNull pointer dereference\tfile\tmain.d\n@error_frame_added\t7\tmain.d\tgo\n@error_frame_added\t13\tmain.d\tmain')"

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
check "does-not-trace: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.stdout_per_line programs.structured_errors,program_started 0,move 8,"

echo "deprecation: the build shows the compiler's messages about main.d as the student wrote it"
build_program program-tests/deprecation
check "deprecation: build exit code" "${build_exit_code}" 0
diff "${work_dir}/build-output" program-tests/deprecation/expected_output.txt || exit_code=1
run_program 'ok'
check "deprecation: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched programs.stdout programs.stdout_per_line programs.executed_lines programs.structured_errors,program_started 0,@line_started 11,@variable_changed 11 steps 1,@line_started 12,@line_started 6,move 6,"

echo "prints: each print in main.d is sent with its line"
build_program program-tests/prints
check "prints: build exit code" "${build_exit_code}" 0
check "prints: build output" "$(cat "${work_dir}/build-output")" ""
run_program 'ok'
diff <(grep -v '^@line_started\|^@variable_changed' "${work_dir}/received") program-tests/prints/expected_calls.txt || exit_code=1
check "prints: exit code" "${program_exit_code}" 0
check "prints: output" "$(cat "${work_dir}/output")" "written"

rm -r "${work_dir}"
exit ${exit_code}
