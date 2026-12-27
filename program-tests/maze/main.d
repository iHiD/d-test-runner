import maze;
import std.stdio;

void main()
{
    move();
    turnLeft();
    if (canMove())
    {
        move();
    }
    writeln("Finished");
}
