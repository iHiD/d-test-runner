/// Usage: syntax_check <file.d>
/// Exits with 1 if DMD's own parser finds an error in the file, and with 0 if it parses.
/// bin/build-program.sh uses it to tell a syntax error from other compile errors.
import dmd.astbase : ASTBase;
import dmd.errorsink : ErrorSinkLatch;
import dmd.globals : global;
import dmd.id : Id;
import dmd.identifier : Identifier;
import dmd.parse : Parser;
import dmd.target : target, Target;
import std.file : readText;

int main(string[] args)
{
    if (args.length != 2)
        return 2;
    Id.initialize();
    global._init();
    target.os = Target.OS.linux;
    target.isX86_64 = true;
    ASTBase.Type._init();

    auto code = readText(args[1]) ~ "\0";
    auto m = new ASTBase.Module(&(args[1])[0], Identifier.idPool("main"), false, false);
    auto errors = new ErrorSinkLatch();
    scope parser = new Parser!ASTBase(m, code, false, errors, null, false);
    parser.nextToken();
    parser.parseModule();
    return errors.sawErrors ? 1 : 0;
}
