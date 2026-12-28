import maze;
import std.conv : to;

int walk(int[] xs, int i)
{
    return xs[i];
}

void main()
{
    move();
    int[] xs = [1, 2];
    auto n = to!int("12");
    walk(xs, n);
}
