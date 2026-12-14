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
import ./application/service.bend as S
import ./application/sessions.bend as Sessions
import ./application/room.bend as Room
import ./terminal/watch.bend as W
import ./terminal/screen.bend as Screen
import 0x8d5f1a30a3a3ca63c64b43b43f3bed41/os.bend as TtyOs
import ./domain/pool.bend as P
import ./application/legacy.bend as Legacy
import ./application/rooms.bend as Rooms
import ./application/policy.bend as Policy
import ./application/expand.bend as Expand
import ./application/views.bend as V
import ./application/sandbox.bend as Sandbox
import ./application/maintenance.bend as Maintenance
import ./application/cleanup.bend as Cleanup

def help() -> String:
  "The Git Inn — A Bend & Breakfast for Git clones.\n\ngit inn [--pool PATH] COMMAND [--json]\n"
  ++ "  --version [--details]\n"
  ++ "  init [--name NAME] [--time-zone IANA_ID]\n"
  ++ "  setup SOURCE --rooms N [--repo NAME] [--base-branch main] [--remote origin] [--sync on-claim|both|none]\n"
  ++ "  expand --rooms N [--repo NAME] [--source SOURCE] [--table|--json]\n"
  ++ "  doctor [--sandbox [--session NAME] [--probe-remote]]\n"
  ++ "  maintenance [--repo REPO] [--json] (read-only)\n"
  ++ "  maintenance remove CHECKOUT REF TIP [CHECKOUT REF TIP ...] (--dry-run | --apply) [--json]\n"
  ++ "  instructions [--repo REPO]\n"
  ++ "  import FILE --root DIR --repo REPO (--dry-run | --legacy-stopped)\n"
  ++ "  repo set-sync REPO both|on-claim|none|ff-only [--dry-run] (return all rooms first)\n"
  ++ "  repo add REPO [--base-branch main] [--remote origin] [--sync both|on-claim|none|ff-only] | repo list\n"
  ++ "  checkout add REPO PATH [--name NAME] | checkout list\n"
  ++ "  book TASK [--session NAME] [--repo REPO] (session defaults to CODEX_THREAD_ID)\n"
  ++ "  resume | leave | retry [--session NAME] [--repo REPO]\n"
  ++ "  These four session commands print text in a terminal and JSON with --json or redirected stdout.\n"
  ++ "  room [--session NAME] [--repo REPO] [--path|--json] (read-only)\n"
  ++ "  --path prints only the verified checkout path. In a shell, run dir=$(git inn room --path) && cd -- \"$dir\"\n"
  ++ "  claim NAME|auto --task TASK [--repo REPO] [--prefer NAME] [--owner ID] [--token TOKEN]\n"
  ++ "  heartbeat NAME --token TOKEN [--owner ID]\n"
  ++ "  release NAME --token TOKEN [--owner ID]\n"
  ++ "  recover NAME --action claim|release --token TOKEN [--owner ID]\n"
  ++ "  Use --token=VALUE for tokens starting with --.\n"
  ++ "  status [--repo REPO] [--details] [--stale-minutes 60] [--fast | --json --show-tokens]\n"
  ++ "  history [NAME] [--repo REPO] [--owner ID] [--details] [--include-heartbeats] [--limit 30] [--before SEQUENCE]\n"
  ++ "  Views: --table | --json | --watch [--interval 3]   --width COLUMNS   --color auto|always|never\n"
  ++ "Pool: --pool, REPO_POOL, nearest pool or checkout marker. Init defaults to the current directory and UTC.\n"
  ++ "Owner: --owner, REPO_POOL_OWNER or CODEX_THREAD_ID.\n"
  ++ "repo add defaults to ff-only (both). For agent pools use --sync on-claim. Use --sync none for local-only work. Release can switch to the base branch."

def number(n: Maybe<&2, Nat>) -> C.TaskIO(Nat):
  match n:
    case Some{+v}:
      do C.TaskIO<Nat>:
        C.usage(Nat.is_le(v, 4294967295n), "Numeric option out of range.")
        return v
    case None{}:
      C.fail(Nat, 2, "usage", "Expected an unsigned integer.")

def reserve(db: U32, name: String, repo: String, prefer: String, owner: String, task: String, token: String) -> C.TaskIO(String):
  match token:
    case "":
      do C.TaskIO<String>:
        id : String <- D.random_id()
        fresh : String <- D.random_id()
        S.request(db, name, repo, prefer, P.Credentials{owner, fresh}, S.New{id, task})
    case existing:
      S.request(db, name, repo, prefer, P.Credentials{owner, existing}, S.Resume{task})

def claim(+db: U32, +a: A.Args, +name: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    A.only(a, ["--owner", "--task", "--token", "--repo", "--prefer"])
    +auto : Bool = String.eq(name, "auto")
    C.usage(Bool.not(auto && A.has(a, "--token")), "Resuming a claim requires an explicit checkout.")
    C.usage(auto || Bool.not(A.has(a, "--prefer")), "--prefer requires claim auto.")
    owner : String <- A.owner(a)
    task : String <- A.required(a, "--task")
    Schema.ensure(db)
    reserve(db, name, A.get(a, "--repo"), A.get(a, "--prefer"), owner, task, A.get(a, "--token"))

def owned(+db: U32, +a: A.Args, +name: String, job: S.Job) -> C.TaskIO(String):
  do C.TaskIO<String>:
    C.usage(Bool.not(String.eq(name, "auto")), "An explicit checkout name is required.")
    owner : String <- A.owner(a)
    token : String <- A.required(a, "--token")
    Schema.ensure(db)
    S.request(db, name, "", "", P.Credentials{owner, token}, job)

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

def show(+db: U32, +query: Screen.Query, +details: Bool, tokens: Bool, +width: Nat, +color: Bool,
         ms: Nat, watch: Bool, table: Bool) -> C.TaskIO(String):
  match watch table:
    case True{} _:
      W.run(db, query, details, width, color, ms)
    case False{} False{}:
      Screen.data(db, query, details, tokens)
    case False{} True{}:
      do C.TaskIO<String>:
        dims : Maybe<&1, U32 & U32> <- C.lift(Maybe<&1, U32 & U32>, TtyOs.size())
        data : String <- Screen.data(db, query, details, False{})
        Screen.table(db, query, details, data, Nat.max(40n, W.width(W.size(dims, width))), color)

def view(+db: U32, +a: A.Args, +history: Bool, name: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    A.only(a, List.append(&2, String, ["--repo", "--details", "--table", "--watch", "--width", "--color", "--interval"],
      Bool.pick(+List<String>, history, ["--owner", "--limit", "--before", "--include-heartbeats"], ["--fast", "--show-tokens", "--stale-minutes"])))
    +fast : Bool = A.has(a, "--fast")
    +watch : Bool = A.has(a, "--watch")
    +json : Bool = A.has(a, "--json")
    +tokens : Bool = A.has(a, "--show-tokens")
    +explicit : Bool = A.has(a, "--table")
    C.usage(json || Bool.not(tokens), "Showing tokens requires --json.")
    C.usage(Bool.not(fast && tokens), "Fast status never shows tokens.")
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
    Schema.ensure(db)
    show(db, query, A.has(a, "--details"), tokens, width, paint, ms, watch, table)

def command(+db: U32, +a: A.Args, words: +List<String>) -> C.TaskIO(String):
  match words:
    case "expand" <> Nil{}:
      Expand.expand(db, a)
    case "instructions" <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, ["--repo"])
        C.usage(Bool.not(A.has(a, "--json")), "Instructions are Markdown. Omit --json.")
        Instructions.run(db, A.get(a, "--repo"))
    case "repo" <> "add" <> name <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, ["--base-branch", "--remote", "--sync"])
        R.repo_add(db, name, C.nonempty(A.get(a, "--base-branch"), "main"),
          C.nonempty(A.get(a, "--remote"), "origin"), A.get(a, "--sync"))
    case "repo" <> "list" <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, [])
        Schema.ensure(db)
        R.repo_list(db)
    case "checkout" <> "add" <> repo <> path <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, ["--name"])
        R.checkout_add(db, repo, path, A.get(a, "--name"))
    case "checkout" <> "list" <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, [])
        Schema.ensure(db)
        R.checkout_list(db)
    case "book" <> task <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, ["--session", "--repo"])
        session : String <- A.session(a)
        Sessions.book(db, session, A.get(a, "--repo"), task)
    case "resume" <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, ["--session", "--repo"])
        session : String <- A.session(a)
        Schema.ensure(db)
        Sessions.run(db, session, A.get(a, "--repo"), Sessions.Resume{})
    case "leave" <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, ["--session", "--repo"])
        session : String <- A.session(a)
        Schema.ensure(db)
        Sessions.run(db, session, A.get(a, "--repo"), Sessions.ReturnRoom{})
    case "retry" <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, ["--session", "--repo"])
        session : String <- A.session(a)
        Schema.ensure(db)
        Sessions.retry(db, session, A.get(a, "--repo"))
    case "claim" <> name <> Nil{}:
      claim(db, a, name)
    case "heartbeat" <> name <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, ["--owner", "--token"])
        owned(db, a, name, S.Heartbeat{})
    case "release" <> name <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, ["--owner", "--token"])
        owned(db, a, name, S.Release{})
    case "recover" <> name <> Nil{}:
      do C.TaskIO<String>:
        A.only(a, ["--owner", "--token", "--action"])
        +op : String <- A.required(a, "--action")
        C.usage(C.contains(["claim", "release"], op), "Action must be claim or release.")
        owned(db, a, name, Bool.pick(S.Job, String.eq(op, "claim"), S.Resume{""}, S.Release{}))
    case "status" <> Nil{}:
      view(db, a, False{}, "")
    case "history" <> Nil{}:
      view(db, a, True{}, "")
    case "history" <> name <> Nil{}:
      view(db, a, True{}, name)
    case _:
      C.fail(String, 2, "usage", "Unknown command or invalid arguments. Run git inn -h for help.")

def doctor(+a: A.Args, path: String, sandbox: Bool) -> C.TaskIO(String):
  match sandbox:
    case True{}:
      do C.TaskIO<String>:
        A.only(a, ["--sandbox", "--session", "--probe-remote"])
        Sandbox.run(path, A.get(a, "--session"), A.has(a, "--probe-remote"), A.has(a, "--json"))
    case False{}:
      do C.TaskIO<String>:
        A.only(a, [])
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, (do C.TaskIO<String>:
          Schema.ensure(db)
          V.doctor(db)
        ), D.close(db))

def version_text(identity: String, details: Bool, lines: +List<String>) -> String:
  match details lines:
    case False{} short <> _:
      short
    case _ _:
      identity ++ "\nschema " ++ Schema.latest()

def dispatch(+a: A.Args, path: String, words: +List<String>, show_help: Bool, version: Bool) -> C.TaskIO(String):
  match words show_help version:
    case _ True{} _:
      C.TaskIO.pure(String, help())
    case _ False{} True{}:
      do C.TaskIO<String>:
        +identity : String <- Build.identity()
        return version_text(identity, A.has(a, "--details"), String.split(identity, '\n'))
    case Nil{} _ _:
      C.TaskIO.pure(String, help())
    case "setup" <> url <> Nil{} _ _:
      Rooms.setup(a, path, url)
    case "init" <> Nil{} _ _:
      do C.TaskIO<String>:
        A.only(a, ["--name", "--time-zone"])
        R.init(C.nonempty(path, "."), A.get(a, "--name"), A.get(a, "--time-zone"))
    case "doctor" <> Nil{} _ _:
      doctor(a, path, A.has(a, "--sandbox"))
    case "maintenance" <> Nil{} _ _:
      do C.TaskIO<String>:
        A.only(a, ["--repo"])
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Maintenance.run(db, A.get(a, "--repo"), A.has(a, "--json")), D.close(db))
    case "maintenance" <> "remove" <> items _ _:
      do C.TaskIO<String>:
        A.only(a, ["--dry-run", "--apply"])
        +apply : Bool = A.has(a, "--apply")
        +dry : Bool = A.has(a, "--dry-run")
        C.usage((apply || dry) && Bool.not(apply && dry), "Choose exactly one of --dry-run or --apply.")
        selections : +List<Cleanup.Item> <- Cleanup.select(items, [])
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Cleanup.run(db, selections, apply), D.close(db))
    case "maintenance" <> _ _ _:
      C.fail(String, 2, "usage", "Unexpected maintenance arguments.")
    case "room" <> Nil{} _ _:
      do C.TaskIO<String>:
        A.only(a, ["--session", "--repo", "--path"])
        C.usage(Bool.not(A.has(a, "--path") && A.has(a, "--json")), "Choose either --path or --json.")
        session : String <- A.session(a)
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Room.lookup(db, session, A.get(a, "--repo"), A.has(a, "--path")), D.close(db))
    case "room" <> _ _ _:
      C.fail(String, 2, "usage", "Unexpected room arguments.")
    case "repo" <> "set-sync" <> repo <> mode <> Nil{} _ _:
      do C.TaskIO<String>:
        A.only(a, ["--dry-run"])
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Policy.set_sync(db, repo, mode, A.has(a, "--dry-run")), D.close(db))
    case "repo" <> "set-sync" <> _ _ _:
      C.fail(String, 2, "usage", "Expected repo set-sync REPO POLICY [--dry-run].")
    case "import" <> file <> Nil{} _ _:
      do C.TaskIO<String>:
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Legacy.run(db, a, file), D.close(db))
    case "import" <> _ _ _:
      C.fail(String, 2, "usage", "Expected one import file.")
    case +args _ _:
      do C.TaskIO<String>:
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, Recovery.display(db, args, A.has(a, "--json"), command(db, a, args)), D.close(db))

def room_command(words: +List<String>) -> Bool:
  match words:
    case "room" <> Nil{}:
      True{}
    case _:
      False{}

def execute() -> C.TaskIO(String):
  do C.TaskIO<String>:
    +args : A.Args <- A.read()
    configured : String <- C.env("REPO_POOL")
    path : String = C.nonempty(A.get(args, "--pool"), configured)
    +help_requested : Bool = A.has(args, "--help") || A.has(args, "-h")
    +version : Bool = A.has(args, "--version")
    # Help and version output must never be mistaken for a checkout path.
    C.usage(Bool.not(A.has(args, "--path")) || (room_command(A.words(args)) && Bool.not(help_requested || version)),
      "Use --path only with room.")
    out : String <- dispatch(args, path, A.words(args), help_requested, version)
    return out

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
  IO.bind(Result<&1, &1, C.Problem, String>, Unit, execute(), finish)
