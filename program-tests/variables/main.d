import maze;

int walk(int steps)
{
    int walked = 0;
    while (canMove() && walked < steps)
    {
        move();
        walked++;
    }
    return walked;
}

void main()
{
    int walked = walk(2);
    string[] turns;
    turns ~= "left";
    turnLeft();
}
