import maze;
import std.stdio : writeln, writefln, write, stdout;
import std.algorithm : map;

string greet(string name)
{
    writeln("greeting ", name);
    return "Hello, " ~ name;
}

void main()
{
    writeln("steps: ", 2, " ", [1, 2]);
    move();
    writeln(greet("D"));
    writefln("%d%%", 50);
    writefln!"%s and %s"(1, "two");
    write("a\ttab", '\n');
    writeln();
    writeln([1, 2, 3].map!(x => x * 2));
    stdout.writeln("written");
}
