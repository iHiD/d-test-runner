# Synopsis:
# Turn DMD's error output into one @error_raised event for each error.

# Variables:
# kind: syntax or compile. A syntax error is sent alone, because the errors
# after it can follow from it.

# Input:
# DMD's error output. Each error starts with `main.d(3,17): Error: message`
# (the column is there with -vcolumns), followed by the source line and a
# caret. Lines after it that aren't another message, such as
# `main.d(2,1):        unmatched {`, add to the error's raw text.

# Example:
# dmd -o- -vcolumns main.d 2>&1 | awk -v kind=compile -f bin/compile-errors.awk

function escape(text,    result, i, c) {
    result = ""
    for (i = 1; i <= length(text); i++) {
        c = substr(text, i, 1)
        if (c == "\\") result = result "\\\\"
        else if (c == "\t") result = result "\\t"
        else if (c == "\r") result = result "\\r"
        else if (c == "\n") result = result "\\n"
        else result = result c
    }
    return result
}

function flush(    event) {
    if (message == "") return
    if (kind != "syntax" || sent == 0) {
        event = "@error_raised\t" kind "\t" line "\t\t" escape(message)
        if (file != "") event = event "\tfile\t" escape(file)
        if (column != "") event = event "\tstart_column\t" column
        print event "\traw\t" escape(raw)
        sent++
    }
    message = ""
}

/^[^ ()]+\([0-9]+(,[0-9]+)?\): Error: / {
    flush()
    place = substr($0, 1, index($0, "): Error: ") - 1)
    file = substr(place, 1, index(place, "(") - 1)
    split(substr(place, index(place, "(") + 1), at, ",")
    line = file == "main.d" ? at[1] : ""
    column = file == "main.d" ? at[2] : ""
    message = substr($0, index($0, "): Error: ") + 10)
    raw = $0
    next
}

/^Error: / {
    flush()
    file = ""; line = ""; column = ""
    message = substr($0, 8)
    raw = $0
    next
}

/^[^ ()]+\([0-9]+(,[0-9]+)?\): (Deprecation|Warning): / { flush(); next }

message != "" { raw = raw "\n" $0 }

END { flush() }
