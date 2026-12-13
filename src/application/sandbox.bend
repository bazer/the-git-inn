import Base
import ./common.bend as C
import ./discovery.bend as Discovery
import ../domain/pool.bend as P
import ../domain/readiness.bend as G
import ../git/local.bend as Git
import ../git/remote.bend as Remote
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../storage/schema.bend as Schema

# Only fixed strings and validated checkout names reach either renderer.
type Finding is Data:
  Finding{status: String, remedy: String}

type Check is Data:
  Check{capability: String, checkout: String, finding: Finding}

def ok() -> Finding:
  Finding{"ok", ""}

def skipped() -> Finding:
  Finding{"untested", ""}

def unavailable(remedy: String) -> Finding:
  Finding{"unavailable", remedy}

def passed(f: Finding) -> Bool:
  Finding{status, _} = f
  String.eq(status, "ok")

def healthy(c: Check) -> Bool:
  Check{_, _, Finding{status, _}} = c
  C.contains(["ok", "untested"], status)

def render(json: Bool, c: Check) -> String:
  match json:
    case True{}:
      Check{key, room, Finding{state, hint}} = c
      "{\"capability\":\"" ++ key ++ "\",\"checkout\":\"" ++ room ++ "\",\"status\":\"" ++ state ++ "\",\"remedy\":\"" ++ hint ++ "\"}"
    case False{}:
      Check{key, +room, Finding{state, +hint}} = c
      Bool.pick(String, String.is_empty(room), "", room ++ " ") ++ key ++ " " ++ state
        ++ Bool.pick(String, String.is_empty(hint), "", " — " ++ hint)

def format_checks(checks: +List<Check>, +json: Bool) -> +List<String>:
  match checks:
    case Nil{}:
      []
    case c <> rest:
      render(json, c) <> format_checks(rest, json)

def report(+checks: +List<Check>, +json: Bool) -> C.TaskIO(String):
  +good = List.all(~&2, ~Check, ~healthy, checks)
  lines = format_checks(checks, json)
  +text = String.join(lines, Bool.pick(String, json, ",", "\n"))
  +out = Bool.pick(String, json, "{\"healthy\":" ++ Bool.pick(String, good, "true", "false") ++ ",\"checks\":[" ++ text ++ "]}", text)
  Bool.pick(C.TaskIO(String), good, C.TaskIO.pure(String, out), C.reject(String, C.Unhealthy{out}))

def recovered(result: Result<&1, &1, C.Problem, Finding>, fallback: Finding) -> Finding:
  match result:
    case Done{f}:
      f
    case Fail{C.Diagnostic{3, _}}:
      unavailable("Wait for the current writer to finish and retry.")
    case Fail{_}:
      fallback

def attempt(action: C.TaskIO(Finding), fallback: Finding) -> C.TaskIO(Finding):
  do C.TaskIO<Finding>:
    result : Result<&1, &1, C.Problem, Finding> <- C.lift(Result<&1, &1, C.Problem, Finding>, action)
    return recovered(result, fallback)

# Never leave a writer transaction open while probing another resource.
def writer(+db: U32, writable: Bool) -> C.TaskIO(Finding):
  match writable:
    case False{}:
      C.TaskIO.pure(Finding, Finding{"denied", "Allow writes to the file and its directory."})
    case True{}:
      do C.TaskIO<Finding>:
        D.exec(db, "PRAGMA busy_timeout=0")
        acquired : Bool <- D.try_lock(db)
        Bool.pick(C.TaskIO(Finding), acquired, (do C.TaskIO<Finding>:
          D.exec(db, "ROLLBACK")
          return ok()
        ), C.TaskIO.pure(Finding, unavailable("Wait for the current writer to finish and retry.")))

# Opening a read-only WAL database can create read-only -shm and -wal
# files that keep blocking writers after the database permissions change.
# Check before opening, including when discovery followed a marker.
def open_pool(+root: String) -> C.TaskIO(U32):
  do C.TaskIO<U32>:
    +dir : String = root ++ "/.repo-pool-bend"
    +file : String = dir ++ "/pool.db"
    exists : Bool <- Git.test("-f", file)
    directory : Bool <- Git.test("-w", dir)
    writable : Bool <- Git.test("-w", file)
    Bool.pick(C.TaskIO(U32), exists && Bool.not(directory && writable),
      C.abort(U32, 4, "database_denied"), R.open(root))

def marker(+path: String, id: String, name: String) -> C.TaskIO(Finding):
  do C.TaskIO<Finding>:
    +file : String = R.marker(path)
    exists : Bool <- Git.test("-f", file)
    link : Bool <- Git.test("-L", path ++ "/.git")
    C.require(exists && Bool.not(link), 2, "marker", "Missing or invalid marker.")
    +gate : U32 <- R.connect(file)
    C.finally(Finding, (do C.TaskIO<Finding>:
      D.exec(gate, "PRAGMA busy_timeout=0")
      bound : Bool <- R.belongs(gate, id, name)
      C.require(bound, 2, "marker", "Check the marker binding.")
      directory : Bool <- Git.test("-w", path ++ "/.git")
      writable : Bool <- Git.test("-w", file)
      writer(gate, directory && writable)
    ), D.close(gate))

def local(+path: String) -> C.TaskIO(Finding):
  do C.TaskIO<Finding>:
    valid : Bool <- Git.independent(path)
    C.require(valid, 2, "checkout", "Check the checkout path.")
    status : Git.Output <- Git.git(path, ["-c", "core.fsmonitor=false", "ls-files", "--cached", "--", ".gitignore"])
    return Bool.pick(Finding, Git.ok(status), ok(), unavailable("Check read access to the Git index."))

def remote(+path: String, config: G.Config) -> C.TaskIO(Finding):
  match config:
    case G.Config{_, "", _}:
      C.TaskIO.pure(Finding, skipped())
    case G.Config{base, +name, +expected}:
      do C.TaskIO<Finding>:
        C.name(name)
        actual : String <- Remote.identity(path, name)
        C.require(P.present(expected) && String.eq(expected, actual), 2, "remote", "Remote identity mismatch.")
        r : Git.Output <- Git.git_env(path, ["-c", "credential.interactive=false", "-c", "credential.helper=",
          "ls-remote", "--exit-code", "--refs", "--", name, "refs/heads/" ++ base],
          ["GIT_ASKPASS=/bin/false", "SSH_ASKPASS=/bin/false",
           "GIT_SSH_COMMAND=ssh -o BatchMode=yes -o StrictHostKeyChecking=yes"], 5000)
        return Bool.pick(Finding, Git.ok(r), ok(), unavailable("Check connectivity, noninteractive access and the remote base branch."))

def room(id: String, checkout: R.Checkout, git: Bool, probe: Bool) -> C.TaskIO(+List<Check>):
  R.Checkout{+name, +path, config} = checkout
  do C.TaskIO<+List<Check>>:
    +gate : Finding <- attempt(marker(path, id, name), unavailable("Verify the marker and its pool binding."))
    +work : Finding <- Bool.pick(C.TaskIO(Finding), git, attempt(local(path), unavailable("Verify the independent clone and its path.")), C.TaskIO.pure(Finding, skipped()))
    network : Finding <- Bool.pick(C.TaskIO(Finding), probe && passed(work) && passed(gate),
      attempt(remote(path, config), unavailable("Verify the registered fetch remote and its identity.")), C.TaskIO.pure(Finding, skipped()))
    return Check{"marker_write", name, gate} <> Check{"git_local", name, work} <> Check{"remote", name, network} <> Nil{}

def rooms(+db: U32, +id: String, names: +List<String>, +git: Bool, +probe: Bool, +legacy: Bool) -> C.TaskIO(+List<Check>):
  match names:
    case Nil{}:
      C.TaskIO.pure(+List<Check>, [])
    case +name <> rest:
      do C.TaskIO<+List<Check>>:
        C.name(name)
        checkout : R.Checkout <- Bool.pick(C.TaskIO(R.Checkout), legacy, (do C.TaskIO<R.Checkout>:
          path : String <- D.scalar(db, "SELECT path FROM checkouts WHERE name=?", [name])
          return R.Checkout{name, path, G.Config{"", "", ""}}
        ), R.checkout(db, name, ""))
        here : +List<Check> <- room(id, checkout, git, probe)
        tail : +List<Check> <- rooms(db, id, rest, git, probe, legacy)
        return List.append(&2, Check, here, tail)

def unchecked() -> +List<Check>:
  [Check{"marker_write", "", skipped()}, Check{"git_local", "", skipped()}, Check{"remote", "", skipped()}]

def pool(+db: U32, git: Bool, probe: Bool) -> C.TaskIO(+List<Check>):
  do C.TaskIO<+List<Check>>:
    write : Finding <- writer(db, True{})
    id : String <- R.pool_id(db)
    version : String <- Schema.version(db)
    +names : +List<String> <- R.candidates(db, "", "")
    details : +List<Check> <- rooms(db, id, names, git, probe, String.eq(version, "1"))
    return Check{"discovery", "", ok()} <> Check{"database_write", "", write} <>
      Bool.pick(+List<Check>, Nat.is_eq(List.length(&2, String, names), 0n), unchecked(), details)

def pool_result(result: Result<&1, &1, C.Problem, +List<Check>>) -> +List<Check>:
  match result:
    case Done{checks}:
      checks
    case Fail{_}:
      Check{"discovery", "", ok()} <> Check{"database_write", "", unavailable("Check the pool schema and SQLite writer access.")} <> unchecked()

def located(result: Result<&1, &1, C.Problem, U32>, git: Bool, probe: Bool) -> C.TaskIO(+List<Check>):
  match result:
    case Fail{C.Diagnostic{4, "database_denied"}}:
      C.TaskIO.pure(+List<Check>, Check{"discovery", "", skipped()} <>
        Check{"database_write", "", Finding{"denied", "Allow writes to pool.db and its private directory."}} <> unchecked())
    case Fail{_}:
      C.TaskIO.pure(+List<Check>, Check{"discovery", "", unavailable("Use --pool PATH and check access to the private pool directory.")} <> Check{"database_write", "", skipped()} <> unchecked())
    case Done{+db}:
      do C.TaskIO<+List<Check>>:
        outcome : Result<&1, &1, C.Problem, +List<Check>> <- C.lift(Result<&1, &1, C.Problem, +List<Check>>,
          C.finally(+List<Check>, pool(db, git, probe), D.close(db)))
        return pool_result(outcome)

# GNU env distinguishes an executable that cannot run from a missing one.
def availability(tool: String, r: Result<&1, &1, U32 & String, U32 & (String & String)>) -> Finding:
  match r:
    case Done{(0, _)}:
      ok()
    case Done{(126, _)}:
      Finding{"denied", "Allow execution of " ++ tool ++ "."}
    case _:
      unavailable("Install " ++ tool ++ " and check PATH.")

def executable(+tool: String) -> C.TaskIO(Finding):
  do C.TaskIO<Finding>:
    version : Result<&1, &1, U32 & String, U32 & (String & String)> <-
      C.lift(Result<&1, &1, U32 & String, U32 & (String & String)>, Process.run("env", [tool, "--version"], "", 4096, 5000))
    return availability(tool, version)

def run(path: String, session: String, probe: Bool, json: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    thread : String <- C.env("CODEX_THREAD_ID")
    identity : Finding = Bool.pick(Finding, P.present(C.nonempty(session, thread)), ok(), unavailable("Supply --session NAME or set CODEX_THREAD_ID."))
    +git : Finding <- executable("git")
    flock : Finding <- executable("flock")
    hash : Finding <- executable("sha256sum")
    result : Result<&1, &1, C.Problem, U32> <- C.lift(Result<&1, &1, C.Problem, U32>, Discovery.locate(path, root => open_pool(root)))
    checks : +List<Check> <- located(result, passed(git), probe)
    report(Check{"session", "", identity} <> Check{"git", "", git} <>
      Check{"flock", "", flock} <> Check{"sha256sum", "", hash} <> checks, json)
