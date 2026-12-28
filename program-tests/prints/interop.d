module interop;

import core.stdc.stdio : FILE, fflush, fopen, fprintf, fputc, fputs, stderr;
import core.stdc.stdlib : getenv, strtol;
import core.sys.posix.stdio : getline;
import core.sys.posix.unistd : _exit;

/// The line of the code that called a function.
/// An int doesn't convert to it, so move(3) doesn't compile.
struct Caller
{
    private int line;

    @disable this();

    private this(int line)
    {
        this.line = line;
    }

    static Caller here(int line = __LINE__)
    {
        return Caller(line);
    }
}

private __gshared FILE* calls;
private __gshared FILE* replies;
private __gshared char* reply;
private __gshared size_t replySize;

// No scope guard, catch block, destructor or module destructor in the student's code runs after _exit.
private noreturn stop(int code)
{
    fflush(null);
    _exit(code);
}

private string send(string name, int line, const(char[])[] args)
{
    fprintf(calls, "%.*s\t%d", cast(int) name.length, name.ptr, line);
    foreach (arg; args)
        fprintf(calls, "\t%.*s", cast(int) arg.length, arg.ptr);
    fputc('\n', calls);
    fflush(calls);

    auto length = getline(&reply, &replySize, replies);
    if (length < 0)
        stop(1);
    if (length > 0 && reply[length - 1] == '\n')
        length--;

    size_t tab = 0;
    while (tab < length && reply[tab] != '\t')
        tab++;
    auto status = reply[0 .. tab];
    if (status == "done")
        stop(0);
    if (status != "ok")
        stop(1);
    return tab < length ? reply[tab + 1 .. length].idup : "";
}

/// Sends a call with the line of the student's code that made it, and returns the reply's value.
string exec(string name, Caller at, const(char[])[] args...)
{
    return send(name, at.line, args);
}

/// Turns a number into the text that a call sends.
string text(long number)
{
    char[24] digits;
    size_t start = digits.length;
    const negative = number < 0;
    ulong rest = negative ? -cast(ulong) number : number;
    do
    {
        digits[--start] = cast(char)('0' + rest % 10);
        rest /= 10;
    }
    while (rest > 0);
    if (negative)
        digits[--start] = '-';
    return digits[start .. $].idup;
}

/// Turns a boolean into the text that a call sends.
string text(bool value)
{
    return value ? "true" : "false";
}

/// Reads the number in a reply.
int number(string value)
{
    return cast(int) strtol((value ~ '\0').ptr, null, 10);
}

// The program reports that it started before main runs, even if it never makes a call.
shared static this()
{
    auto callsPath = getenv("INTEROP_CALLS");
    auto repliesPath = getenv("INTEROP_REPLIES");

    if (callsPath)
        calls = fopen(callsPath, "w");
    if (calls && repliesPath)
        replies = fopen(repliesPath, "r");
    if (!calls || !replies)
    {
        fputs("INTEROP_CALLS and INTEROP_REPLIES must name the two pipes.\n", stderr);
        _exit(1);
    }
    send("program_started", 0, null);
}
