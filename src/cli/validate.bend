import Base
import ./args.bend as A
import ./catalog.bend as Catalog
import ../application/common.bend as C
import ../domain/pool.bend as P

# A single insertion, deletion, substitution or transposition is enough to
# suggest a known spelling. Never copy caller input into a diagnostic.
def near(a: String, b: String) -> Bool:
  match a b:
    case SNil{} SNil{}:
      True{}
    case SNil{} SCon{_, tail}:
      String.is_empty(tail)
    case SCon{_, tail} SNil{}:
      String.is_empty(tail)
    case SCon{+x, +xs} SCon{+y, +ys}:
      Bool.pick(Unit -> Bool, Char.is_eq(x, y), _ => near(xs, ys),
        _ => String.eq(xs, ys) || String.eq(xs, SCon{y, ys}) || String.eq(SCon{x, xs}, ys)
          || (String.starts_with(xs, SCon{y, ""}) && String.starts_with(ys, SCon{x, ""})
          && String.eq(String.drop(xs, 1n), String.drop(ys, 1n))))(Unit{})

def suggestion(entries: +List<Catalog.Entry>, +key: String) -> String:
  match entries:
    case Nil{}:
      "Unknown command. Run git inn help commands."
    case entry <> rest:
      +name = Catalog.name(entry)
      Bool.pick(Unit -> String, near(key, name), _ => "Unknown command. Did you mean git inn " ++ name ++ "?", _ => suggestion(rest, key))(Unit{})

def found(key: String, result: Maybe<&2, Catalog.Entry>) -> C.TaskIO(Catalog.Entry):
  match result:
    case Some{entry}:
      C.TaskIO.pure(Catalog.Entry, entry)
    case None{}:
      C.fail(Catalog.Entry, 2, "usage", suggestion(Catalog.entries(), key))

def entry(+key: String) -> C.TaskIO(Catalog.Entry):
  found(key, Catalog.find(Catalog.entries(), key))

def topic(key: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    page : Catalog.Entry <- entry(key)
    return Catalog.page(page)

def help(words: +List<String>) -> C.TaskIO(String):
  match words:
    case Nil{}:
      C.TaskIO.pure(String, Catalog.short())
    case +key <> Nil{}:
      Bool.pick(Unit -> C.TaskIO(String), String.eq(key, "commands"),
        _ => C.TaskIO.pure(String, Catalog.commands()), _ => topic(key))(Unit{})
    case args:
      topic(String.join(args, " "))

def command(words: +List<String>) -> String:
  match words:
    case +key <> sub <> _:
      nested = String.eq(key, "pool") || String.eq(key, "maintenance")
      Bool.pick(Unit -> String, nested, _ => key ++ " " ++ sub, _ => key)(Unit{})
    case key <> _:
      key
    case Nil{}:
      ""

def contextual(words: +List<String>) -> C.TaskIO(String):
  match words:
    case Nil{}:
      C.TaskIO.pure(String, Catalog.short())
    case args:
      do C.TaskIO<String>:
        page : Catalog.Entry <- entry(command(args))
        return Catalog.page(page)

# Consume the same literal words and placeholders printed by help. A
# bracketed final operand is optional. Removal has its own triple parser.
def accepts(parts: +List<String>, words: +List<String>) -> Bool:
  match parts words:
    case Nil{} Nil{}:
      True{}
    case arg <> Nil{} Nil{}:
      String.starts_with(arg, "[")
    case +part <> more +word <> rest:
      +free = C.contains(["TASK", "SOURCE", "PATH", "FILE", "[ROOM]", "[N]", "N"], part)
      +policy = String.eq(part, "POLICY") && C.contains(["on-book", "both", "none"], word)
      ((free && P.present(word)) || policy || (Bool.not(free || String.eq(part, "POLICY")) && String.eq(part, word))) && accepts(more, rest)
    case _ _:
      False{}

def removal(words: +List<String>) -> Bool:
  match words:
    case key <> sub <> _:
      String.eq(key, "maintenance") && String.eq(sub, "remove")
    case _:
      False{}

def shape(e: Catalog.Entry, +words: +List<String>) -> Bool:
  Bool.pick(Unit -> Bool, removal(words), _ => True{},
    _ => accepts(String.split(Catalog.usage(e), ' '), words))(Unit{})

def constraints(+a: A.Args, words: +List<String>) -> C.TaskIO(Unit):
  match words:
    case "pool" <> "import" <> _:
      C.usage(A.has(a, "--root") && A.has(a, "--repo"), "Use pool import FILE --root DIR --repo NAME.")
    case "doctor" <> Nil{}:
      C.usage(A.has(a, "--sandbox") || Bool.not(A.has(a, "--session") || A.has(a, "--probe-remote")),
        "Use --sandbox with --probe-remote or --session.")
    case "room" <> Nil{}:
      C.usage(Bool.not(A.has(a, "--path") && A.has(a, "--json")), "Choose either --path or --json.")
    case "status" <> room <> Nil{}:
      C.name(room)
    case "history" <> room <> Nil{}:
      C.name(room)
    case _:
      C.TaskIO.pure(Unit, Unit{})

def validate(+a: A.Args, +words: +List<String>) -> C.TaskIO(Unit):
  A.Args{_, opts} = a
  do C.TaskIO<Unit>:
    +e : Catalog.Entry <- entry(command(words))
    C.usage(A.allowed(opts, "--pool" <> Catalog.options(e)), "Unsupported option. Run git inn help " ++ Catalog.name(e) ++ ".")
    C.usage(shape(e, words), "Expected git inn " ++ Catalog.usage(e) ++ ". Run git inn help " ++ Catalog.name(e) ++ ".")
    +mode : String = A.get(a, "--sync")
    C.usage(C.contains(["", "on-book", "both", "none"], mode), "Choose --sync on-book, both or none.")
    Bool.pick(C.TaskIO(Unit), A.has(a, "--repo"), C.name(A.get(a, "--repo")), C.TaskIO.pure(Unit, Unit{}))
    constraints(a, words)
