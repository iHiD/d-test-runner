/// bin/build-program.sh builds a copy of main.d that imports this module in
/// place of std.stdio. Everything else in std.stdio comes through the public
/// import, and the module's own write, writeln, writef and writefln win over
/// std.stdio's. Each takes the line that called it as a template parameter,
/// and sends @stdout_written with that line on the calls pipe in place of
/// writing to stdout.
module worlds_stdio;

public import std.stdio;
static import std.stdio;

void write(int line = __LINE__, T...)(T args)
{
    static if (T.length)
    {
        import std.conv : text;

        send(line, text(args), false);
    }
}

void writeln(int line = __LINE__, T...)(T args)
{
    static if (T.length)
    {
        import std.conv : text;

        send(line, text(args), true);
    }
    else
        send(line, "", true);
}

void writef(alias fmt, int line = __LINE__, A...)(A args)
{
    import std.format : format;

    send(line, format!fmt(args), false);
}

void writef(int line = __LINE__, Char, A...)(in Char[] fmt, A args)
{
    import std.format : format;

    send(line, format(fmt, args), false);
}

void writefln(alias fmt, int line = __LINE__, A...)(A args)
{
    import std.format : format;

    send(line, format!fmt(args), true);
}

void writefln(int line = __LINE__, Char, A...)(in Char[] fmt, A args)
{
    import std.format : format;

    send(line, format(fmt, args), true);
}

private __gshared int pipe = -2;

// Without a calls pipe, the text goes to stdout as std.stdio would write it.
private void send(int line, const(char)[] text, bool newline) @trusted
{
    import core.stdc.stdlib : getenv;
    import core.sys.posix.fcntl : O_WRONLY, open;
    import core.sys.posix.unistd : write;
    import std.conv : to;

    if (pipe == -2)
    {
        auto path = getenv("INTEROP_CALLS");
        pipe = path ? open(path, O_WRONLY) : -1;
    }
    if (pipe < 0)
    {
        std.stdio.write(text);
        if (newline)
            std.stdio.write('\n');
        return;
    }

    char[] event;
    event.reserve(text.length + 32);
    event ~= "@stdout_written\t";
    event ~= line.to!string;
    event ~= '\t';
    foreach (c; text)
    {
        switch (c)
        {
        case '\\': event ~= `\\`; break;
        case '\t': event ~= `\t`; break;
        case '\n': event ~= `\n`; break;
        case '\r': event ~= `\r`; break;
        default: event ~= c;
        }
    }
    if (newline)
        event ~= `\n`;
    event ~= '\n';

    // One write per event keeps it whole, and in order with the world's calls.
    const(char)[] rest = event;
    while (rest.length)
    {
        auto written = write(pipe, rest.ptr, rest.length);
        if (written <= 0)
            return;
        rest = rest[written .. $];
    }
}
