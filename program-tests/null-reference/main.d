import maze;

class Robot { int steps; }

void go(Robot r)
{
    r.steps++;
}

void main()
{
    Robot r;
    go(r);
}
