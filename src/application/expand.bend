import Base
import ../storage/schema.bend as Schema
import ./common.bend as C
import ./views.bend as V
import ./rooms.bend as Rooms
import ../cli/args.bend as A
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../git/local.bend as Git
import ../git/remote.bend as Remote

# Only consult effective fetch URLs from registered, still-bound clones.
# A changed or credential-bearing URL is never passed to clone.
def candidate(path: String, remote: String, expected: String, gate: R.Gate) -> C.TaskIO(String):
  match gate:
    case R.Refused{_}:
      C.TaskIO.pure(String, "")
    case R.Opened{handle}:
      do C.TaskIO<String>:
        D.close(handle)
        +dir : String = path
        raw : Git.Output <- Git.git(dir, ["remote", "get-url", remote])
        +url : String = Git.line(raw)
        digest : String <- Remote.digest(url, dir, Rooms.safe(url))
        Bool.pick(C.TaskIO(String), String.eq(digest, expected), Rooms.source(url, dir), C.TaskIO.pure(String, ""))

def find(names: +List<String>, +db: U32, +remote: String, +expected: String) -> C.TaskIO(String):
  match names:
    case Nil{}:
      C.fail(String, 2, "source_required", "No safe clone source found. Supply --source matching the registered remote.")
    case +name <> rest:
      do C.TaskIO<String>:
        +path : String <- D.scalar(db, "SELECT path FROM checkouts WHERE name=?", [name])
        id : String <- R.pool_id(db)
        gate : R.Gate <- R.gate(path, id, name, False{})
        +url : String <- candidate(path, remote, expected, gate)
        Bool.pick(C.TaskIO(String), String.is_empty(url), find(rest, db, remote, expected), C.TaskIO.pure(String, url))

def select(db: U32, repo: String, remote: String, identity: String, supplied: String) -> C.TaskIO(String):
  match supplied:
    case "":
      do C.TaskIO<String>:
        +handle : U32 = db
        names : +List<String> <- R.candidates(handle, repo, "")
        find(names, handle, remote, identity)
    case raw:
      do C.TaskIO<String>:
        cwd : String <- Git.canonical(".")
        Rooms.source(raw, cwd)

def run(+db: U32, +repo: String, root: String, +n: Nat, supplied: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    total : String <- D.scalar(db, "SELECT CAST(count(*) AS TEXT) FROM checkouts WHERE repository=?", [repo])
    current : Nat <- C.number(Nat.read(total))
    Bool.pick(C.TaskIO(String), Nat.is_ge(current, n), Rooms.report(db, repo, "[]"),
      (do C.TaskIO<String>:
        +id : String <- D.scalar(db, "SELECT remote_identity FROM repositories WHERE name=?", [repo])
        C.require(Bool.not(String.is_empty(id)), 2, "source_unbound", "No registered remote identity. Use setup for a new repository.")
        +remote : String <- D.scalar(db, "SELECT remote FROM repositories WHERE name=?", [repo])
        base : String <- D.scalar(db, "SELECT base_branch FROM repositories WHERE name=?", [repo])
        url : String <- select(db, repo, remote, id, supplied)
        Rooms.provision(db, repo, root, url, base, remote, n)
      ))

def render(db: U32, report: String, healthy: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    out : String <- D.scalar(db, "SELECT (?1->>'repository')||'  '||(?1->>'total')||' rooms'||char(10)"
      ++ "||'Added '||(?1->'added')||char(10)||'Unavailable '||(?1->'unavailable')||char(10)"
      ++ "||'Issues '||(?1->'issues')||char(10)||(?1->>'next')", [report])
    V.diagnosis(out, healthy)

def formatted(db: U32, table: Bool, result: Result<&1, &1, C.Problem, String>) -> C.TaskIO(String):
  match table result:
    case True{} Done{out}:
      render(db, out, True{})
    case True{} Fail{C.Unhealthy{out}}:
      render(db, out, False{})
    case False{} Done{out}:
      C.TaskIO.pure(String, out)
    case _ Fail{issue}:
      C.reject(String, issue)

def expand(+db: U32, +a: A.Args) -> C.TaskIO(String):
  do C.TaskIO<String>:
    A.only(a, ["--rooms", "--repo", "--source", "--table"])
    +table : Bool = A.has(a, "--table")
    C.usage(Bool.not(table && A.has(a, "--json")), "Choose one output format.")
    n : Nat <- Rooms.count(a)
    +supplied : String = A.get(a, "--source")
    Bool.pick(C.TaskIO(Unit), A.has(a, "--source"), Rooms.validate_source(supplied), C.TaskIO.pure(Unit, Unit{}))
    Schema.ensure(db)
    +repo : String <- R.auto_repo(db, A.get(a, "--repo"))
    R.repo_exists(db, repo)
    +root : String <- D.scalar(db, "SELECT root FROM settings", [])
    result : Result<&1, &1, C.Problem, String> <- C.lift(Result<&1, &1, C.Problem, String>,
      Rooms.serialized(root, run(db, repo, root, n, supplied)))
    formatted(db, table, result)
