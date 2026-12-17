import Base
import ./cli/build.bend as Build
import ./storage/schema.bend as Schema
import ./cli/args.bend as A
import ./application/common.bend as C
import ./application/recovery.bend as Recovery
import ./application/instructions.bend as Instructions
import ./storage/db.bend as D
import ./storage/registry.bend as R
import ./application/discovery.bend as Discovery
import ./application/sessions.bend as Sessions
import ./application/room.bend as Room
import ./terminal/watch.bend as W
import ./terminal/screen.bend as Screen
import 0x8d5f1a30a3a3ca63c64b43b43f3bed41/os.bend as TtyOs
import ./application/legacy.bend as Legacy
import ./application/views.bend as V
import ./application/sandbox.bend as Sandbox
import ./application/maintenance.bend as Maintenance
import ./application/cleanup.bend as Cleanup

import ./application/config.bend as Config
import ./cli/catalog.bend as Catalog
import ./cli/validate.bend as Validate

def number(n: Maybe<&2, Nat>) -> C.TaskIO(Nat):
  match n:
    case Some{+v}:
      do C.TaskIO<Nat>:
        C.usage(Nat.is_le(v, 4294967295n), "Numeric option out of range.")
        return v
    case None{}:
      C.fail(Nat, 2, "usage", "Expected an unsigned integer.")

def interval(parts: +List<String>) -> C.TaskIO(Nat):
  match parts:
    case secs <> Nil{}:
      do C.TaskIO<Nat>:
        n : Nat <- number(Nat.read(secs))
        return Nat.mul(n, 1000n)
    case secs <> +fraction <> Nil{}:
      do C.TaskIO<Nat>:
        C.usage(Nat.is_le(String.length(fraction), 3n) && Bool.not(String.is_empty(fraction)), "Use seconds with up to 3 decimals.")
        n : Nat <- number(Nat.read(C.nonempty(secs, "0")))
        ms : Nat <- number(Nat.read(String.take(fraction ++ "000", 3n)))
        return Nat.add(Nat.mul(n, 1000n), ms)
    case _:
      C.fail(Nat, 2, "usage", "Invalid interval.")

def show(+db: U32, +query: Screen.Query, +details: Bool, +width: Nat, +color: Bool,
         ms: Nat, watch: Bool, table: Bool) -> C.TaskIO(String):
  match watch table:
    case True{} _:
      W.run(db, query, details, width, color, ms)
    case False{} False{}:
      Screen.data(db, query, details)
    case False{} True{}:
      do C.TaskIO<String>:
        dims : Maybe<&1, U32 & U32> <- C.lift(Maybe<&1, U32 & U32>, TtyOs.size())
        +data : String <- Screen.data(db, query, details)
        Bool.pick(C.TaskIO(String), Screen.single(query), Screen.room(db, data),
          Screen.table(db, query, details, data, Nat.max(40n, W.width(W.size(dims, width))), color))

def view(path: String, +a: A.Args, +history: Bool, +name: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +fast : Bool = A.has(a, "--fast")
    +watch : Bool = A.has(a, "--watch")
    +json : Bool = A.has(a, "--json")
    +explicit : Bool = A.has(a, "--table")
    C.usage(Bool.not((json && (watch || explicit)) || (watch && explicit)), "Choose one output format.")
    C.usage(watch || Bool.not(A.has(a, "--interval")), "--interval requires --watch.")
    +tty : Bool <- C.lift(Bool, TtyOs.stdout_tty())
    term : String <- C.env("TERM")
    +interactive : Bool = tty && Bool.not(String.eq(term, "dumb"))
    C.usage(Bool.not(watch) || interactive, "Watch requires an interactive terminal.")
    +style : String = C.nonempty(A.get(a, "--color"), "auto")
    C.usage(C.contains(["auto", "always", "never"], style), "Unknown color mode.")
    auto : Bool <- C.lift(Bool, TtyOs.color_enabled())
    paint : Bool = String.eq(style, "always") || (interactive && auto && String.eq(style, "auto"))
    +width : Nat <- number(Nat.read(C.nonempty(A.get(a, "--width"), "512")))
    C.usage(Nat.is_ge(width, 40n) && Nat.is_le(width, 4096n), "Expected width 40 to 4096.")
    +ms : Nat <- interval(String.split(C.nonempty(A.get(a, "--interval"), "3"), '.'))
    C.usage(Nat.is_ge(ms, 100n) && Nat.is_le(ms, 3600000n), "Interval must be 0.1 to 3600 seconds.")
    +minutes : Nat <- number(Nat.read(C.nonempty(A.get(a, "--stale-minutes"), "60")))
    C.usage(Nat.is_gt(minutes, 0n), "--stale-minutes must be positive.")
    limit : Nat <- number(Nat.read(C.nonempty(A.get(a, "--limit"), Bool.pick(String, watch, "0", "30"))))
    before : String <- A.before(A.get(a, "--before"))
    query : Screen.Query = Screen.Query{history, A.get(a, "--repo"), name, A.get(a, "--owner"), A.has(a, "--include-heartbeats"), limit, before, minutes, fast}
    table : Bool = Bool.not(json) && (tty || explicit || A.has(a, "--width") || A.has(a, "--color"))
    +db : U32 <- Discovery.locate(path, R.open)
    C.finally(String, (do C.TaskIO<String>:
      Schema.ensure(db)
      show(db, query, A.has(a, "--details") || Bool.not(history || String.is_empty(name)), width, paint, ms, watch, table)
    ), D.close(db))

def version_text(identity: String, details: Bool, lines: +List<String>) -> String:
  match details lines:
    case False{} short <> _:
      short
    case _ _:
      identity ++ "\nschema " ++ Schema.latest()

def booking(db: U32, session: String, repo: String, words: +List<String>) -> C.TaskIO(String):
  match words:
    case "book" <> task <> Nil{}:
      Sessions.book(db, session, repo, task)
    case "resume" <> Nil{}:
      Sessions.run(db, session, "", Sessions.Resume{})
    case "leave" <> Nil{}:
      Sessions.run(db, session, "", Sessions.ReturnRoom{})
    case "retry" <> Nil{}:
      Sessions.retry(db, session, "")
    case _:
      C.fail(String, 2, "usage", "Expected a booking command.")

def remove(path: String, +a: A.Args, +items: +List<String>, scripted: Bool) -> C.TaskIO(String):
  match scripted:
    case True{}:
      do C.TaskIO<String>:
        +apply : Bool = A.has(a, "--apply")
        C.usage(Bool.not(apply && A.has(a, "--dry-run")), "Choose exactly one of --dry-run or --apply.")
        selections : +List<Cleanup.Item> <- Cleanup.select(items, [])
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Cleanup.run(db, selections, apply), D.close(db))
    case False{}:
      do C.TaskIO<String>:
        C.usage(Bool.not(A.has(a, "--json")),
          "Scripts must supply ROOM REF TIP and --dry-run or --apply. See git inn help maintenance remove.")
        device : String <- Cleanup.terminal(items)
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Cleanup.interactive(db, device, items), D.close(db))

def doctor(+a: A.Args, path: String, sandbox: Bool, json: Bool) -> C.TaskIO(String):
  match sandbox:
    case True{}:
      do C.TaskIO<String>:
        session : String <- A.identity(a)
        Sandbox.run(path, session, A.has(a, "--probe-remote"), json)
    case False{}:
      do C.TaskIO<String>:
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, (do C.TaskIO<String>:
          Schema.ensure(db)
          V.doctor(db, json)
        ), D.close(db))

# Compare command names once. Expanding string patterns here duplicates
# the fallback (including its DB and session handling) at every split.
type Route is Data:
  HelpCommand{}
  PoolCommand{importing: Bool}
  DoctorCommand{}
  InstructionsCommand{}
  MaintenanceCommand{removing: Bool}
  RoomCommand{}
  StatusCommand{}
  HistoryCommand{}
  OtherCommand{}

def route(words: +List<String>) -> Route:
  match words:
    case Nil{}:
      OtherCommand{}
    case +word <> rest:
      +sub = Maybe.default(&2, String, List.head(&2, String, rest), "")
      views = Bool.pick(Route, String.eq(word, "status"), StatusCommand{},
        Bool.pick(Route, String.eq(word, "history"), HistoryCommand{}, OtherCommand{}))
      guest = Bool.pick(Route, String.eq(word, "room"), RoomCommand{},
        Bool.pick(Route, String.eq(word, "instructions"), InstructionsCommand{}, views))
      admin = Bool.pick(Route, String.eq(word, "doctor"), DoctorCommand{},
        Bool.pick(Route, String.eq(word, "maintenance"), MaintenanceCommand{String.eq(sub, "remove")}, guest))
      Bool.pick(Route, String.eq(word, "help"), HelpCommand{},
        Bool.pick(Route, String.eq(word, "pool"), PoolCommand{String.eq(sub, "import")}, admin))

def dispatch(+a: A.Args, path: String, command: Route, words: +List<String>, json: Bool) -> C.TaskIO(String):
  match command words:
    case PoolCommand{True{}} _ <> _ <> file <> Nil{}:
      Legacy.import_pool(a, path, file)
    case PoolCommand{_} args:
      Config.run(a, path, args)
    case DoctorCommand{} _ <> Nil{}:
      doctor(a, path, A.has(a, "--sandbox"), json)
    case InstructionsCommand{} _ <> Nil{}:
      do C.TaskIO<String>:
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Instructions.run(db, A.get(a, "--repo")), D.close(db))
    case MaintenanceCommand{_} _ <> Nil{}:
      do C.TaskIO<String>:
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Maintenance.run(db, A.get(a, "--repo"), json), D.close(db))
    case MaintenanceCommand{True{}} _ <> _ <> items:
      remove(path, a, items, A.has(a, "--apply") || A.has(a, "--dry-run"))
    case RoomCommand{} _ <> Nil{}:
      do C.TaskIO<String>:
        session : String <- A.session(a)
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Room.display(db, session, A.has(a, "--path"), json), D.close(db))
    case StatusCommand{} _ <> rest:
      view(path, a, False{}, String.join(rest, ""))
    case HistoryCommand{} _ <> rest:
      view(path, a, True{}, String.join(rest, ""))
    case _ +args:
      do C.TaskIO<String>:
        session : String <- A.session(a)
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, (do C.TaskIO<String>:
          Schema.ensure(db)
          Recovery.display(db, json, booking(db, session, A.get(a, "--repo"), args))
        ), D.close(db))

def execute(+a: A.Args, words: +List<String>, help: Bool, version: Bool, command: Route, json: Bool) -> C.TaskIO(String):
  A.Args{_, +opts} = a
  match words help version command:
    case Nil{} False{} True{} _:
      do C.TaskIO<String>:
        C.usage(A.allowed(opts, ["--version", "--details"]), "Use git inn --version [--details].")
        +identity : String <- Build.identity()
        return version_text(identity, A.has(a, "--details"), String.split(identity, '\n'))
    case _ _ True{} _:
      C.fail(String, 2, "usage", "Use git inn --version [--details] on its own.")
    case _ <> rest _ _ HelpCommand{}:
      do C.TaskIO<String>:
        C.usage(A.allowed(opts, ["--pool", "--help", "-h"]), "Use git inn help COMMAND.")
        Validate.help(rest)
    case args True{} _ _:
      do C.TaskIO<String>:
        C.usage(Bool.not(A.has(a, "--path")), "Use --path only with room.")
        Validate.contextual(args)
    case Nil{} _ _ _:
      do C.TaskIO<String>:
        C.usage(A.allowed(opts, ["--pool"]), "Expected a command. Run git inn -h.")
        return Catalog.short()
    case +args _ _ selected:
      do C.TaskIO<String>:
        Validate.validate(a, args)
        configured : String <- C.env("REPO_POOL")
        path : String = C.nonempty(A.get(a, "--pool"), configured)
        dispatch(a, path, selected, args, json)

def run(argv: +List<String>, json: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +a : A.Args <- A.parse(argv, [], [], "")
    +words : +List<String> = A.words(a)
    execute(a, words, A.has(a, "-h") || A.has(a, "--help"), A.has(a, "--version"), route(words), json)

def finish(result: Result<&1, &1, C.Problem, String>) -> IO(Unit):
  match result:
    case Done{out}:
      IO.print(out)
    case Fail{C.Diagnostic{status, message}}:
      IO.die(Unit, status, message)
    case Fail{C.Unhealthy{report}}:
      do IO<Unit>:
        IO.print(report)
        IO.exit(4)

def main() -> IO(Unit):
  do IO<Unit>:
    raw : List<String> <- IO.args()
    +argv : +List<String> = A.arguments(List.drop(&1, String, raw, 1n), [])
    tty : Bool <- TtyOs.stdout_tty()
    +json : Bool = C.contains(argv, "--json") || Bool.not(tty)
    result : Result<&1, &1, C.Problem, String> <- run(argv, json)
    rendered : Result<&1, &1, C.Problem, String> <- Recovery.diagnostic(result, json)
    finish(rendered)
