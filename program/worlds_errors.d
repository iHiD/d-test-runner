/// bin/build-program.sh links every program with this module and with
/// `-L--wrap=_d_run_main`. The C `main` that DMD generates calls
/// `_d_run_main` with the student's `main`, and the linker sends that call
/// here. This module passes druntime its own `main`, which runs the
/// student's inside a `try`. If an exception escapes, it sends
/// @error_raised and one @error_frame_added for each place in main.d, then
/// throws the exception again, so druntime prints it and exits with 1 as before.
module worlds_errors;

private alias MainFunc = extern (C) int function(char[][] args);

private extern (C) int __real__d_run_main(int argc, char** argv, MainFunc mainFunc);

private __gshared MainFunc studentMain;

extern (C) int __wrap__d_run_main(int argc, char** argv, MainFunc mainFunc)
{
    studentMain = mainFunc;
    return __real__d_run_main(argc, argv, &guardedMain);
}

private extern (C) int guardedMain(char[][] args)
{
    // A read through a null pointer throws an error in place of the signal.
    import etc.linux.memoryerror : registerMemoryErrorHandler;

    registerMemoryErrorHandler();
    try
        return studentMain(args);
    catch (Throwable t)
    {
        report(t);
        throw t;
    }
}

private struct Frame
{
    int line;
    string function_;
}

private void report(Throwable t) nothrow
{
    try
    {
        auto frames = framesInMain(t);
        auto line = 0;
        if (isMain(t.file))
            line = cast(int) t.line;
        else if (frames.length)
            line = frames[0].line;

        string event = "@error_raised\truntime\t" ~ (line ? number(line) : "")
            ~ "\t" ~ escape(typeName(t)) ~ "\t" ~ escape(t.msg);
        if (line)
            event ~= "\tfile\tmain.d";
        event ~= "\n";
        foreach (frame; frames)
            event ~= "@error_frame_added\t" ~ number(frame.line) ~ "\tmain.d\t" ~ escape(frame.function_) ~ "\n";
        send(event);
    }
    catch (Throwable)
    {
    }
}

private bool isMain(const(char)[] file) pure nothrow @safe
{
    return file == "main.d" || file == "./main.d";
}

/// Strips `object.` from the types every program can name without an import, such as `Exception`.
private string typeName(Throwable t)
{
    auto name = typeid(t).name;
    enum prefix = "object.";
    return name.length > prefix.length && name[0 .. prefix.length] == prefix ? name[prefix.length .. $] : name;
}

/// druntime writes each frame as `./main.d:4 int main.walk(int[], int) [0x55555559d774]`.
/// The function becomes `walk`, and `_Dmain` becomes `main`.
private Frame[] framesInMain(Throwable t)
{
    import std.algorithm.searching : findSplitBefore, findSplit;
    import std.conv : to;
    import std.string : lastIndexOf, indexOf;

    Frame[] frames;
    if (!t.info)
        return frames;
    foreach (entry; t.info)
    {
        auto place = entry.findSplit(" ");
        auto colon = place[0].lastIndexOf(':');
        if (colon < 0 || !isMain(place[0][0 .. colon]))
            continue;
        int line;
        try
            line = place[0][colon + 1 .. $].to!int;
        catch (Exception)
            continue;

        auto function_ = place[2].findSplitBefore(" [0x")[0];
        auto bracket = function_.indexOf('(');
        if (bracket >= 0)
            function_ = function_[0 .. bracket];
        auto space = function_.lastIndexOf(' ');
        if (space >= 0)
            function_ = function_[space + 1 .. $];
        if (function_ == "_Dmain")
            function_ = "main";
        enum prefix = "main.";
        if (function_.length > prefix.length && function_[0 .. prefix.length] == prefix)
            function_ = function_[prefix.length .. $];
        frames ~= Frame(line, function_.idup);
    }
    return frames;
}

private string number(long value)
{
    import std.conv : to;

    return value.to!string;
}

private string escape(const(char)[] text)
{
    string result;
    foreach (c; text)
    {
        switch (c)
        {
        case '\\': result ~= `\\`; break;
        case '\t': result ~= `\t`; break;
        case '\n': result ~= `\n`; break;
        case '\r': result ~= `\r`; break;
        default: result ~= c;
        }
    }
    return result;
}

private void send(const(char)[] event)
{
    import core.stdc.stdlib : getenv;
    import core.sys.posix.fcntl : O_WRONLY, open;
    import core.sys.posix.unistd : close, write;

    auto path = getenv("INTEROP_CALLS");
    if (!path)
        return;
    auto pipe = open(path, O_WRONLY);
    if (pipe < 0)
        return;
    while (event.length)
    {
        auto written = write(pipe, event.ptr, event.length);
        if (written <= 0)
            break;
        event = event[written .. $];
    }
    close(pipe);
}
