module maze;

import interop;

// Each function's last parameter fills itself in with the line of the code that calls it.

/// Moves the character one cell forward.
void move(Caller at = Caller.here())
{
    interop.exec("move", at);
}

/// Turns the character 90 degrees to its left.
void turnLeft(Caller at = Caller.here())
{
    interop.exec("turn_left", at);
}

/// Turns the character 90 degrees to its right.
void turnRight(Caller at = Caller.here())
{
    interop.exec("turn_right", at);
}

/// Says whether the cell ahead of the character is free.
bool canMove(Caller at = Caller.here())
{
    return interop.exec("can_move", at) == "true";
}

/// Says whether the cell to the character's left is free.
bool canTurnLeft(Caller at = Caller.here())
{
    return interop.exec("can_turn_left", at) == "true";
}

/// Says whether the cell to the character's right is free.
bool canTurnRight(Caller at = Caller.here())
{
    return interop.exec("can_turn_right", at) == "true";
}
