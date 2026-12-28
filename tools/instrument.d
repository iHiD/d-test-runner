/// Usage: instrument <main.d>
///
/// Writes a copy of the file to stdout with calls to program/worlds_trace.d
/// added before each statement, for bin/build-program.sh to build with
/// -debug=worlds. Every addition goes inside the line it belongs to, so each
/// statement keeps its line, and stack traces and errors still name the
/// student's lines.
///
/// Each function body starts with a Frame:
///
///     void walk(int steps)
///     {debug(worlds) static import worlds_trace; debug(worlds) worlds_trace.Frame!2 __wf0; ...
///
/// and each statement gets a check of the variables in scope, then its line:
///
///     debug(worlds) if (!__ctfe) { __wf0.c(0, "steps", steps); __wf0.at(7); } move();
///
/// Code in `debug(worlds)` may break `pure`, `nothrow`, `@nogc` and `@safe`,
/// and `__ctfe` keeps the tracer out of code that runs while compiling.
/// A body that isn't in braces, such as `if (c) x++;`, is put in braces with
/// its check. After each declaration, a `scope(exit)` sends the variable's
/// last change when its block ends, which covers a function's last line.
/// If the file doesn't parse, the tool writes nothing and exits with 1.
import dmd.astbase : ASTBase;
import dmd.errorsink : ErrorSinkLatch;
import dmd.globals : global;
import dmd.id : Id;
import dmd.identifier : Identifier;
import dmd.location : Loc;
import dmd.parse : Parser;
import dmd.astenums : InitKind, STC, STMT;
import dmd.target : target, Target;
import dmd.visitor.transitive : ParseTimeTransitiveVisitor;

import std.algorithm.sorting : sort;
import std.array : join;
import std.conv : to;
import std.file : readText;
import std.format : format;
import std.stdio : stdout;

alias AST = ASTBase;

/// Where a statement starts, where its last token starts (the `}` of a
/// block), and where the token after it starts, as byte offsets.
struct Range
{
    size_t start;
    size_t last;
    size_t end;
}

/// The parser, with each statement's range recorded as it is parsed.
class RecordingParser : Parser!AST
{
    const(char)* base;
    Range[void*] ranges;

    this(AST.Module m, const(char)[] code, ErrorSinkLatch errors)
    {
        super(m, code, false, errors, null, false);
        base = code.ptr;
    }

    override AST.Statement parseStatement(int flags, const(char)** endPtr = null, Loc* pEndloc = null)
    {
        auto start = token.ptr;
        auto statement = super.parseStatement(flags, endPtr, pEndloc);
        if (statement)
            ranges[cast(void*) statement] = Range(start - base, prevloc.fileOffset, token.ptr - base);
        return statement;
    }
}

struct Insertion
{
    size_t offset;
    /// Text that ends a statement goes before text that starts the next one at the same offset.
    int phase;
    size_t order;
    string text;
}

enum endPhase = 0;
enum startPhase = 1;

struct Variable
{
    size_t slot;
    string name;
}

/// The variables visible at a point in a function, innermost block last.
class Scope
{
    Scope parent;
    Variable[] variables;
    /// Inside `with`, a name can mean a member of the `with` object, so outer variables aren't checked.
    bool hidesOuter;

    this(Scope parent, bool hidesOuter = false)
    {
        this.parent = parent;
        this.hidesOuter = hidesOuter;
    }

    Variable[] visible()
    {
        Variable[] result;
        if (parent && !hidesOuter)
            result = parent.visible();
        return result ~ variables;
    }
}

class Instrumenter
{
    string code;
    Range[void*] ranges;
    Insertion[] insertions;
    size_t order;
    int functions;

    // The function being instrumented.
    string frame;
    size_t slots;
    Variable[] parameters;
    bool parametersSent;

    this(string code, Range[void*] ranges)
    {
        this.code = code;
        this.ranges = ranges;
    }

    void insert(size_t offset, int phase, string text)
    {
        insertions ~= Insertion(offset, phase, order++, text);
    }

    Range rangeOf(AST.Statement s)
    {
        if (auto range = cast(void*) s in ranges)
            return *range;
        auto start = s.loc.fileOffset;
        return Range(start, start, start);
    }

    bool braced(AST.Statement s)
    {
        auto start = rangeOf(s).start;
        return start < code.length && code[start] == '{';
    }

    void instrument(AST.FuncDeclaration f)
    {
        if (!f.fbody || !braced(f.fbody))
            return;

        frame = "__wf" ~ functions.to!string;
        functions++;
        slots = 0;
        parameters = null;
        parametersSent = false;

        auto header = insertions.length;
        insert(rangeOf(f.fbody).start + 1, startPhase, "");

        auto top = new Scope(null);
        string guards;
        if (auto type = f.type ? f.type.isTypeFunction() : null)
            if (auto list = type.parameterList.parameters)
                foreach (parameter; *list)
                    if (parameter.ident && !(parameter.storageClass & STC.lazy_))
                    {
                        auto variable = Variable(slots++, parameter.ident.toString().idup);
                        parameters ~= variable;
                        guards ~= exitGuard(variable);
                    }
        top.variables = parameters;
        list(statementsOf(f.fbody), top);

        insertions[header].text = format("debug(worlds) static import worlds_trace; debug(worlds) worlds_trace.Frame!%d %s; %s",
            slots, frame, guards);
    }

    AST.Statement[] statementsOf(AST.Statement s)
    {
        if (!s)
            return null;
        if (s.stmt == STMT.Scope)
            return statementsOf((cast(AST.ScopeStatement) s).statement);
        if (s.stmt == STMT.Compound || s.stmt == STMT.CompoundDeclaration)
        {
            auto compound = cast(AST.CompoundStatement) s;
            return compound.statements ? (*compound.statements)[] : null;
        }
        return [s];
    }

    string check(Variable variable)
    {
        return format(`%s.c(%d, "%s", %s); `, frame, variable.slot, variable.name, variable.name);
    }

    string checks(Variable[] variables)
    {
        string text;
        foreach (variable; variables)
            text ~= check(variable);
        return text;
    }

    string exitGuard(Variable variable)
    {
        return "debug(worlds) scope(exit) if (!__ctfe) " ~ check(variable);
    }

    /// The text that checks the variables in scope and announces a line.
    /// The function's first statement announces its line first, then the
    /// parameters, so they are sent on that line.
    string hook(int line, Scope sc)
    {
        string body_;
        if (!parametersSent)
        {
            parametersSent = true;
            body_ = format("%s.at(%d); ", frame, line) ~ checks(sc.visible());
        }
        else
            body_ = checks(sc.visible()) ~ format("%s.at(%d); ", frame, line);
        return "debug(worlds) if (!__ctfe) { " ~ body_ ~ "} ";
    }

    /// How many `static if`, `version` or `debug` blocks the statement is in.
    /// Their declarations aren't checked, because their `scope(exit)` would
    /// run at the end of the enclosing block.
    int conditionals;

    /// The statement after a label, which gets no check of its own.
    AST.Statement unhooked;

    void hookBefore(AST.Statement s, Scope sc)
    {
        if (s is unhooked)
            return;
        insert(rangeOf(s).start, startPhase, hook(s.loc.linnum, sc));
    }

    void list(AST.Statement[] statements, Scope sc)
    {
        foreach (s; statements)
            item(s, sc);
    }

    /// A body of `if`, a loop and so on. A body in braces is a list of
    /// statements. Any other body is put in braces, with its check inside.
    /// `loop` is text that runs first each time round, for loops whose line
    /// sets their variables. A loop's body ends with a check, so a change
    /// made by its last line is sent before the loop's condition runs again.
    void body_(AST.Statement s, Scope sc, string loop = "", bool isLoop = false)
    {
        if (!s)
            return;
        if (braced(s))
        {
            if (loop.length)
                insert(rangeOf(s).start + 1, startPhase, loop);
            list(statementsOf(s), sc);
            if (isLoop)
                insert(rangeOf(s).last, startPhase, endCheck(sc));
            return;
        }
        // A statement that the parser made inside another one has no range of its own, so it can't be put in braces.
        if (cast(void*) s !in ranges)
        {
            unhooked = s;
            item(s, sc);
            return;
        }
        auto range = rangeOf(s);
        insert(range.start, startPhase, "{" ~ loop);
        item(s, sc);
        if (isLoop)
            insert(range.end, endPhase, endCheck(sc));
        insert(range.end, endPhase, "}");
    }

    string endCheck(Scope sc)
    {
        return "debug(worlds) if (!__ctfe) { " ~ checks(sc.visible()) ~ "} ";
    }

    /// The text at the start of a loop's body, which announces the loop's line
    /// again on each round and sends the loop's own variables with it.
    string loopHook(int line, Scope outer, Variable[] own)
    {
        return "debug(worlds) if (!__ctfe) { " ~ checks(outer.visible()) ~ format("%s.at(%d); ", frame, line)
            ~ checks(own) ~ "} ";
    }

    /// `_` is a name for a value that the code doesn't use, so it isn't checked.
    Variable declare(Scope sc, Identifier ident)
    {
        auto variable = Variable(slots++, ident.toString().idup);
        if (variable.name != "_")
            sc.variables ~= variable;
        return variable;
    }

    /// The variables that a declaration statement declares, if it declares only variables.
    AST.VarDeclaration[] varsOf(AST.Statement s, out bool onlyVariables)
    {
        AST.VarDeclaration[] result;
        onlyVariables = true;
        foreach (part; s.stmt == STMT.CompoundDeclaration ? statementsOf(s) : [s])
        {
            auto exp = part.isExpStatement();
            auto declaration = exp && exp.exp ? exp.exp.isDeclarationExp() : null;
            auto var = declaration ? declaration.declaration.isVarDeclaration() : null;
            if (!var)
            {
                onlyVariables = false;
                continue;
            }
            if (var.storage_class & STC.manifest)
                continue;
            if (var._init && var._init.kind == InitKind.void_)
                continue;
            result ~= var;
        }
        return result;
    }

    bool isDeclaration(AST.Statement s)
    {
        if (s.stmt == STMT.CompoundDeclaration)
            return true;
        auto exp = s.isExpStatement();
        return exp && exp.exp && exp.exp.isDeclarationExp();
    }

    Variable[] paramVariables(Scope sc, AST.Parameter param)
    {
        return param && param.ident ? [declare(sc, param.ident)] : null;
    }

    void item(AST.Statement s, Scope sc)
    {
        if (!s)
            return;
        auto line = s.loc.linnum;
        with (STMT) switch (s.stmt)
        {
        case Scope:
            auto inner = (cast(AST.ScopeStatement) s).statement;
            if (braced(s))
                list(statementsOf(inner), new .Scope(sc));
            else
                item(inner, sc);
            return;

        case Compound:
            list(statementsOf(s), sc);
            return;

        case Exp:
        case CompoundDeclaration:
            if (!isDeclaration(s))
            {
                hookBefore(s, sc);
                return;
            }
            bool onlyVariables;
            auto vars = varsOf(s, onlyVariables);
            if (!onlyVariables)
                return;
            hookBefore(s, sc);
            if (conditionals)
                return;
            string after;
            foreach (var; vars)
            {
                auto variable = declare(sc, var.ident);
                after ~= format("debug(worlds) if (!__ctfe) %s.fresh(%d); ", frame, variable.slot) ~ exitGuard(variable);
            }
            if (after.length)
                insert(rangeOf(s).end, endPhase, after);
            return;

        case If:
            auto statement = cast(AST.IfStatement) s;
            hookBefore(s, sc);
            auto then = new .Scope(sc);
            paramVariables(then, statement.param);
            body_(statement.ifbody, then);
            body_(statement.elsebody, new .Scope(sc));
            return;

        case While:
            auto statement = cast(AST.WhileStatement) s;
            hookBefore(s, sc);
            auto inner = new .Scope(sc);
            paramVariables(inner, statement.param);
            body_(statement._body, inner, "", true);
            return;

        case Do:
            hookBefore(s, sc);
            body_((cast(AST.DoStatement) s)._body, new .Scope(sc), "", true);
            return;

        case For:
            auto statement = cast(AST.ForStatement) s;
            hookBefore(s, sc);
            auto loop = new .Scope(sc);
            if (statement._init && isDeclaration(statement._init))
            {
                bool onlyVariables;
                foreach (var; varsOf(statement._init, onlyVariables))
                    declare(loop, var.ident);
            }
            body_(statement._body, new .Scope(loop), loopHook(line, sc, loop.variables), true);
            return;

        case Foreach:
            auto statement = cast(AST.ForeachStatement) s;
            hookBefore(s, sc);
            auto loop = new .Scope(sc);
            if (statement.parameters)
                foreach (param; *statement.parameters)
                    if (param.ident && !(param.storageClass & STC.alias_))
                        declare(loop, param.ident);
            body_(statement._body, new .Scope(loop), loopHook(line, sc, loop.variables), true);
            return;

        case ForeachRange:
            auto statement = cast(AST.ForeachRangeStatement) s;
            hookBefore(s, sc);
            auto loop = new .Scope(sc);
            paramVariables(loop, statement.param);
            body_(statement._body, new .Scope(loop), loopHook(line, sc, loop.variables), true);
            return;

        case Switch:
            auto statement = cast(AST.SwitchStatement) s;
            hookBefore(s, sc);
            auto inner = new .Scope(sc);
            paramVariables(inner, statement.param);
            body_(statement._body, inner);
            return;

        // A case's statements run after its label, so their checks go after it too.
        case Case:
            item((cast(AST.CaseStatement) s).statement, new .Scope(sc));
            return;
        case CaseRange:
            item((cast(AST.CaseRangeStatement) s).statement, new .Scope(sc));
            return;
        case Default:
            item((cast(AST.DefaultStatement) s).statement, new .Scope(sc));
            return;

        // A label must stay right before its loop or switch, for `break label;`,
        // so their check goes before the label. Any other statement after a
        // label gets its check after the label, so `goto label;` runs it.
        case Label:
            auto inner = (cast(AST.LabelStatement) s).statement;
            if (inner && (inner.stmt == For || inner.stmt == Foreach || inner.stmt == ForeachRange
                || inner.stmt == While || inner.stmt == Do || inner.stmt == Switch))
            {
                insert(rangeOf(s).start, startPhase, hook(inner.loc.linnum, sc));
                unhooked = inner;
            }
            item(inner, sc);
            return;

        case With:
            hookBefore(s, sc);
            body_((cast(AST.WithStatement) s)._body, new .Scope(sc, true));
            return;

        case Synchronized:
            hookBefore(s, sc);
            body_((cast(AST.SynchronizedStatement) s)._body, new .Scope(sc));
            return;

        case TryCatch:
            auto statement = cast(AST.TryCatchStatement) s;
            body_(statement._body, new .Scope(sc));
            if (statement.catches)
                foreach (c; *statement.catches)
                    body_(c.handler, new .Scope(sc));
            return;

        case TryFinally:
            // `try {} catch {} finally {}` is a TryCatch inside a TryFinally.
            auto statement = cast(AST.TryFinallyStatement) s;
            if (statement._body && statement._body.stmt == STMT.TryCatch)
                item(statement._body, sc);
            else
                body_(statement._body, new .Scope(sc));
            body_(statement.finalbody, new .Scope(sc));
            return;

        // The body of scope(exit) runs when its block ends, and its check then.
        case ScopeGuard:
            body_((cast(AST.ScopeGuardStatement) s).statement, new .Scope(sc));
            return;

        // `static if`, `version` and `debug` blocks don't open a scope, but
        // declarations in them are left out of the checks after them, because
        // a branch may not be compiled.
        case Conditional:
            auto statement = cast(AST.ConditionalStatement) s;
            conditionals++;
            body_(statement.ifbody, new .Scope(sc));
            body_(statement.elsebody, new .Scope(sc));
            conditionals--;
            return;

        case Pragma:
            body_((cast(AST.PragmaStatement) s)._body, new .Scope(sc));
            return;

        case StaticAssert:
        case Import:
        case Error:
            return;

        default:
            // return, break, continue, goto, throw, mixin, asm, static foreach
            hookBefore(s, sc);
            return;
        }
    }

    string result()
    {
        auto sorted = insertions.dup;
        sorted.sort!((a, b) => a.offset != b.offset ? a.offset < b.offset
            : a.phase != b.phase ? a.phase < b.phase : a.order < b.order);
        string text;
        size_t at = 0;
        foreach (insertion; sorted)
        {
            text ~= code[at .. insertion.offset];
            text ~= insertion.text;
            at = insertion.offset;
        }
        return text ~ code[at .. $];
    }
}

extern (C++) class FunctionFinder : ParseTimeTransitiveVisitor!AST
{
    alias visit = ParseTimeTransitiveVisitor!AST.visit;
    Instrumenter instrumenter;

    extern (D) this(Instrumenter instrumenter)
    {
        this.instrumenter = instrumenter;
    }

    /// Unit tests aren't built, and invariants and module constructors run outside the student's lines.
    bool skipNext;

    override void visitFuncBody(AST.FuncDeclaration f)
    {
        if (!skipNext)
            instrumenter.instrument(f);
        skipNext = false;
        super.visitFuncBody(f);
    }

    override void visit(AST.UnitTestDeclaration d)
    {
        skipNext = true;
        super.visit(d);
    }

    override void visit(AST.InvariantDeclaration d)
    {
        skipNext = true;
        super.visit(d);
    }

    override void visit(AST.StaticCtorDeclaration d)
    {
        skipNext = true;
        super.visit(d);
    }

    override void visit(AST.StaticDtorDeclaration d)
    {
        skipNext = true;
        super.visit(d);
    }
}

int main(string[] args)
{
    if (args.length != 2)
        return 2;
    Id.initialize();
    global._init();
    target.os = Target.OS.linux;
    target.isX86_64 = true;
    AST.Type._init();

    auto source = readText(args[1]);
    auto code = source ~ "\0";
    auto m = new AST.Module(&(args[1])[0], Identifier.idPool("main"), false, false);
    auto errors = new ErrorSinkLatch();
    auto parser = new RecordingParser(m, code, errors);
    parser.nextToken();
    auto members = parser.parseModule();
    if (errors.sawErrors || !members)
        return 1;

    auto instrumenter = new Instrumenter(source, parser.ranges);
    scope finder = new FunctionFinder(instrumenter);
    foreach (member; *members)
        member.accept(finder);
    stdout.write(instrumenter.result());
    return 0;
}
