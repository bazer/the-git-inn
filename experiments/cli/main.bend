import Base
import 0x5f5555443d1284553a2fd7c638a3b40a/cli.bend as Cli

# Parse only. No pool, Git, terminal effects or credential-bearing diagnostics.
def definition() -> Cli.Cmd:
  Cli.cmd("git-inn", "Reserve a Git clone", [
    Cli.arg("--pool <PATH>", "Pool root", [Cli.global(), Cli.env("REPO_POOL")]),
    Cli.arg("--json", "Write JSON", [Cli.global()]),
    Cli.sub("book", "Reserve a room for this session", [
      Cli.arg("<TASK>", "Task description", []),
      Cli.arg("--session <NAME>", "Session name", [Cli.env("CODEX_THREAD_ID")]),
      Cli.arg("--repo <REPO>", "Repository name", []),
    ]),
    Cli.sub("repo", "Manage repositories", [
      Cli.sub("set-sync", "Change synchronization after returning all rooms", [
        Cli.arg("<REPO>", "Repository name", []),
        Cli.arg("<POLICY>", "Synchronization policy", [Cli.one_of(["both", "on-claim", "none", "ff-only"])]),
        Cli.arg("--dry-run", "Preview only", []),
      ]),
    ]),
    Cli.completions(),
  ])

def share(xs: List<String>) -> +List<String>:
  match xs:
    case Nil{}: []
    case x <> rest: x <> share(rest)

def hint(names: +List<String>) -> String:
  match names:
    case name <> _: " Did you mean " ++ name ++ "?"
    case _: ""

# Only print names from the definition. Even the unknown option can contain a token.
def suggestion(view: Cli.View, fault: Cli.ScanFault) -> String:
  Cli.View{_, _, items, globals, _, _} = view
  match fault:
    case Cli.E01{token}: hint(Cli.suggest(token, Cli.long_candidates(List.append(&2, Cli.Item, items, globals))))
    case Cli.E02{name}: hint(Cli.suggest(name, Cli.sub_candidates(items)))
    case _: ""

def session(source: Cli.Src) -> IO(Unit):
  match source:
    case Cli.Absent{}: IO.die(Unit, 2, "Missing session.")
    case Cli.Env{}: IO.print("book session=environment")
    case _: IO.print("book session=argument")

def report(result: Cli.ParseResult, host: Cli.Host) -> IO(Unit):
  match result:
    case Cli.Rejected{path, fault}:
      IO.die(Unit, 2, "Invalid arguments." ++ suggestion(Cli.view_of(definition(), path), fault))
    case Cli.HelpRequested{path, long}: IO.print(Cli.help(definition(), path, long, host))
    case Cli.Accepted{"book" <> Nil{}, fields, _}: session(Cli.field_source(fields, "session"))
    case Cli.Accepted{"repo" <> "set-sync" <> Nil{}, _, _}: IO.print("repo set-sync")
    case Cli.Accepted{"completions" <> Nil{}, fields, _}:
      IO.print(Cli.builtin_page(False{}, definition(), fields))
    case _: IO.print(Cli.help(definition(), [], True{}, host))

def variable(name: String, result: Result<&1, &1, U32 & String, String>) -> Cli.Var:
  match result:
    case Done{value}: Cli.Var{name, value}
    case Fail{_}: Cli.Var{name, ""}

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    thread : Result<&1, &1, U32 & String, String> <- IO.get_env("CODEX_THREAD_ID")
    pool : Result<&1, &1, U32 & String, String> <- IO.get_env("REPO_POOL")
    +host : Cli.Host = Cli.Host{80n, [variable("CODEX_THREAD_ID", thread), variable("REPO_POOL", pool)], False{}, False{}}
    report(Cli.parse(definition(), host, share(List.drop(&1, String, args, 1n))), host)
