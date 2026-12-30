/// The line tracer that tools/instrument.d inserts calls to. The traced
/// program sends its events on the calls pipe, beside the world's calls.
///
/// Each function of main.d gets a Frame, which remembers the last line that
/// started in that call and the last value of each of its variables. Before
/// each statement, the inserted code passes each variable in scope to `c`,
/// which sends @variable_changed for the line before if the value changed,
/// and then calls `at` with the statement's line.
module worlds_trace;

/// After this many lines, the program sends @lines_stopped and runs on untraced.
enum lineLimit = 10_000;
/// Values longer than this are cut short.
enum valueLimit = 200;

private __gshared int pipe = -2;
private __gshared int lines;
private __gshared bool stopped;
/// While a value is being formatted, its own traced code (such as a toString in main.d) sends nothing.
private __gshared bool formatting;

private struct Slot
{
    bool seen;
    // A value with no pointers that fits here is compared by its bytes, and formatted only when they change.
    ubyte[16] bytes;
    string text;
}

struct Frame(size_t size)
{
    private int line;
    // The count of lines sent when this frame sent its last line.
    private int linesAtLine;
    private Slot[size] slots;

    /// The statement on this line is about to run. Several statements on one
    /// line send one @line_started, unless another line was sent between
    /// them, such as a line of a function that one of them called.
    void at(int number) nothrow @trusted
    {
        if (!tracing())
            return;
        if (number == line && lines == linesAtLine)
            return;
        line = number;
        if (++lines > lineLimit)
        {
            stopped = true;
            send("@lines_stopped\t", number, "", "");
            return;
        }
        send("@line_started\t", number, "", "");
        linesAtLine = lines;
    }

    /// The variable in this slot was declared again, so its next value is sent even if it is the same.
    void fresh(size_t slot) nothrow @trusted
    {
        slots[slot].seen = false;
    }

    /// Sends the variable's value with the last line that started, if it changed.
    void c(T...)(size_t slot, string name, ref T value) nothrow @trusted
    {
        if (!tracing())
            return;
        auto s = &slots[slot];
        static if (T.length == 1 && hasNoPointers!(T[0]) && T[0].sizeof <= Slot.bytes.length)
        {
            ubyte[16] bytes;
            bytes[0 .. T[0].sizeof] = (cast(const(ubyte)*) &value[0])[0 .. T[0].sizeof];
            if (s.seen && bytes == s.bytes)
                return;
            s.bytes = bytes;
        }
        string text;
        formatting = true;
        try
            text = formatAll(value);
        catch (Throwable)
            text = null;
        formatting = false;
        if (text is null || (s.seen && text == s.text))
        {
            s.seen = text !is null;
            return;
        }
        s.seen = true;
        s.text = text;
        send("@variable_changed\t", line, name, text);
    }
}

/// Immutable arrays of plain values, such as strings, can't change in place,
/// so their pointer and length stand for their contents.
private template hasNoPointers(T)
{
    import std.traits : hasIndirections, isArray;
    import std.range.primitives : ElementEncodingType;

    static if (isArray!T && !__traits(isStaticArray, T) && is(ElementEncodingType!T == immutable))
        enum hasNoPointers = !hasIndirections!(ElementEncodingType!T);
    else
        enum hasNoPointers = !hasIndirections!T;
}

private bool tracing() nothrow @trusted
{
    import core.stdc.stdlib : getenv;
    import core.sys.posix.fcntl : O_WRONLY, open;

    if (pipe == -2)
    {
        auto path = getenv("INTEROP_CALLS");
        pipe = path ? open(path, O_WRONLY) : -1;
        if (pipe < 0)
            stopped = true;
    }
    return !stopped && !formatting;
}

private string formatAll(T...)(ref T values)
{
    static if (T.length == 1)
        return formatValue(values[0]);
    else
    {
        string text = "(";
        foreach (i, ref value; values)
        {
            auto part = formatValue(value);
            text ~= (i ? ", " : "") ~ (part is null ? "?" : part);
        }
        return text ~ ")";
    }
}

/// Strings and characters are quoted, as D writes them inside an array.
/// Ranges other than arrays aren't formatted, because formatting one runs its
/// code, which can consume input or call the world's functions.
private string formatValue(T)(ref T value)
{
    import std.format : format;
    import std.range.primitives : isInputRange;
    import std.traits : isArray, isCallable, isSomeChar, isSomeString;

    string text;
    static if (isSomeString!T)
    {
        text = format("%s", [value]);
        text = text[1 .. $ - 1];
    }
    else static if (isSomeChar!T)
        text = format("'%s'", value);
    else static if ((isInputRange!T && !isArray!T) || isCallable!T)
        return null;
    else static if (__traits(compiles, format("%s", value)))
        text = format("%s", value);
    else
        return null;
    if (text.length > valueLimit)
        text = text[0 .. valueLimit] ~ "...";
    return text;
}

/// Each event is one write, so it stays whole and in order with the world's calls.
private void send(string event, int line, string name, string value) nothrow @trusted
{
    import core.sys.posix.unistd : write;

    char[24] digits;
    size_t start = digits.length;
    uint rest = line < 0 ? 0 : line;
    do
    {
        digits[--start] = cast(char)('0' + rest % 10);
        rest /= 10;
    }
    while (rest);

    char[] buffer;
    try
    {
        buffer.reserve(event.length + 24 + name.length + value.length * 2);
        buffer ~= event;
        buffer ~= digits[start .. $];
        if (name.length)
        {
            buffer ~= '\t';
            buffer ~= name;
            buffer ~= '\t';
            foreach (ch; value)
            {
                switch (ch)
                {
                case '\\': buffer ~= `\\`; break;
                case '\t': buffer ~= `\t`; break;
                case '\n': buffer ~= `\n`; break;
                case '\r': buffer ~= `\r`; break;
                default: buffer ~= ch;
                }
            }
        }
        buffer ~= '\n';
    }
    catch (Throwable)
        return;

    const(char)[] remaining = buffer;
    while (remaining.length)
    {
        auto written = write(pipe, remaining.ptr, remaining.length);
        if (written <= 0)
            return;
        remaining = remaining[written .. $];
    }
}
