import Base
import ./common.bend as C
import ./discovery.bend as Discovery
import ./rooms.bend as Rooms
import ./expand.bend as Expand
import ./policy.bend as Policy
import ../cli/args.bend as A
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../storage/schema.bend as Schema
import ../git/local.bend as Git
import ../git/remote.bend as Remote
import ../domain/readiness.bend as G
import ../terminal/display.bend as F
import 0x8d5f1a30a3a3ca63c64b43b43f3bed41/os.bend as TtyOs

def policy(+value: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    C.usage(C.contains(["on-book", "both", "none"], value), "Choose on-book, both or none.")
    return Bool.pick(String, String.eq(value, "on-book"), "on-claim", value)

def options(+a: A.Args) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +remote : String = C.nonempty(A.get(a, "--remote"), "origin")
    C.name(remote)
    Git.validate_branch(remote)
    Git.validate_branch(C.nonempty(A.get(a, "--base-branch"), "main"))
    Bool.pick(C.TaskIO(String), A.has(a, "--sync"), policy(A.get(a, "--sync")), C.TaskIO.pure(String, ""))

# Use one registry snapshot, including empty groups and missing paths. Never
# join leases or open a checkout just to describe its configuration.
def inventory(+db: U32, human: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    Schema.ensure(db)
    +data : String <- D.scalar(db, "SELECT json_object('name',s.name,'root',s.root,'time_zone',s.time_zone,'repositories',"
      ++ "json((SELECT json_group_array(json_object('name',r.name,'base_branch',r.base_branch,'remote',r.remote,"
      ++ "'sync_mode',CASE r.sync_mode WHEN 'on-claim' THEN 'on-book' WHEN 'ff-only' THEN 'both' ELSE r.sync_mode END,"
      ++ "'rooms',json((SELECT json_group_array(json_object('name',c.name,'path',c.path) ORDER BY c.name) "
      ++ "FROM checkouts c WHERE c.repository=r.name))) ORDER BY r.name) FROM repositories r))) FROM settings s", [])
    Bool.pick(C.TaskIO(String), human, (do C.TaskIO<String>:
      out : String <- D.scalar(db, "SELECT (?1->'name')||'  '||(?1->'root')||'  '||(?1->>'time_zone')||char(10)||"
        ++ "coalesce(group_concat((r.value->>'name')||'  ·  '||(r.value->>'base_branch')||'  ·  '||(r.value->>'remote')||'  ·  '||"
        ++ "CASE r.value->>'sync_mode' WHEN 'on-book' THEN 'fetch on booking' WHEN 'both' THEN 'fetch on booking and return' ELSE 'never fetch' END"
        ++ "||char(10)||coalesce((SELECT group_concat('  '||(c.value->>'name')||'  '||(c.value->'path'),char(10)) "
        ++ "FROM json_each(r.value,'$.rooms') c),'  No rooms'),char(10)), 'Empty pool. Use pool create SOURCE or pool register PATH --repo NAME.') "
        ++ "FROM json_each(?1,'$.repositories') r", [data])
      return F.sanitize(out, True{}, "")
    ), C.TaskIO.pure(String, data))

def growth(db: U32, human: Bool, root: String, action: C.TaskIO(String)) -> C.TaskIO(String):
  do C.TaskIO<String>:
    result : Result<&1, &1, C.Problem, String> <- C.lift(Result<&1, &1, C.Problem, String>, Rooms.serialized(root, action))
    Expand.formatted(db, human, result)

def create_rooms(db: U32, repo: String, root: String, url: String, n: Nat, settings: R.Group) -> C.TaskIO(String):
  R.Group{base, remote, _, _} = settings
  Rooms.provision(db, repo, root, url, base, remote, n)

def provision(+db: U32, +repo: String, root: String, url: String, n: Nat, +a: A.Args, mode: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    D.exec(db, "BEGIN IMMEDIATE")
    +settings : R.Group <- R.group(db, repo, A.get(a, "--base-branch"), A.get(a, "--remote"), mode)
    R.ensure_group(db, repo, settings)
    D.exec(db, "COMMIT")
    create_rooms(db, repo, root, url, n, settings)

def create(+a: A.Args, +path: String, raw: String, total: String, human: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    n : Nat <- Rooms.count(total)
    mode : String <- options(a)
    cwd : String <- Git.canonical(".")
    +url : String <- Rooms.source(raw, cwd)
    +inferred : String = Rooms.default_name(url)
    +repo : String = C.nonempty(A.get(a, "--repo"), inferred)
    C.name(repo)
    C.usage(Bool.not(String.is_empty(path) && C.contains(["", ".", ".."], inferred)), "Choose a destination with --pool PATH.")
    +destination : String = C.nonempty(path, inferred)
    resolved : Git.Output <- Git.run("realpath", ["-m", "--", destination])
    C.usage(Bool.not(String.eq(Git.line(resolved), url)), "Choose a --pool directory separate from the source.")
    initialized : String <- R.init(destination, A.get(a, "--name"), A.get(a, "--time-zone"))
    +root : String <- Git.canonical(destination)
    +db : U32 <- R.open(root)
    C.finally(String, growth(db, human, root, provision(db, repo, root, url, n, a, mode)), D.close(db))

def expand(+a: A.Args, path: String, total: String, human: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    n : Nat <- Rooms.count(total)
    +source : String = A.get(a, "--source")
    Bool.pick(C.TaskIO(Unit), A.has(a, "--source"), Rooms.validate_source(source), C.TaskIO.pure(Unit, Unit{}))
    +db : U32 <- Discovery.locate(path, R.open)
    C.finally(String, (do C.TaskIO<String>:
      +repo : String <- R.auto_repo(db, A.get(a, "--repo"))
      R.repo_exists(db, repo)
      Schema.ensure(db)
      +root : String <- D.scalar(db, "SELECT root FROM settings", [])
      growth(db, human, root, Expand.run(db, repo, root, n, source))
    ), D.close(db))

def set_sync(+a: A.Args, path: String, value: String, human: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    mode : String <- policy(value)
    +db : U32 <- Discovery.locate(path, R.open)
    C.finally(String, (do C.TaskIO<String>:
      repo : String <- R.auto_repo(db, A.get(a, "--repo"))
      root : String <- D.scalar(db, "SELECT root FROM settings", [])
      +result : String <- Rooms.serialized(root, Policy.run(db, repo, mode, A.has(a, "--dry-run")))
      Bool.pick(C.TaskIO(String), human, D.scalar(db, "SELECT (?1->>'repository')||'  '||(?1->>'old_sync')||' → '||(?1->>'new_sync')"
        ++ "||CASE WHEN ?1->>'dry_run' THEN ' (preview)' WHEN ?1->>'changed' THEN ' (saved)' ELSE ' (unchanged)' END", [result]),
        C.TaskIO.pure(String, result))
    ), D.close(db))

def validate(+path: String, settings: R.Group) -> C.TaskIO(String):
  R.Group{+base, +remote, +mode, +expected} = settings
  do C.TaskIO<String>:
    head : Git.Output <- Git.git(path, ["rev-parse", "--verify", "refs/heads/" ++ base ++ "^{commit}"])
    C.require(Git.ok(head), 2, "base_missing", "Check the local base branch or specify --base-branch for a new repository.")
    local_only : Bool = String.eq(mode, "none") && String.is_empty(expected)
    +id : String <- Remote.identity(path, Bool.pick(String, local_only, "", remote))
    C.require(String.eq(mode, "none") || Bool.not(String.is_empty(id)), 2, "remote_missing", "Check the fetch remote or specify --remote for a new repository.")
    C.require(String.is_empty(expected) || String.eq(expected, id), 2, "remote_mismatch", "Room has a different fetch remote. Check --repo and the clone.")
    Policy.validate(path, G.Config{base, remote, id}, Bool.not(String.eq(mode, "none")))
    return id

def destination(+path: String, +explicit: Bool, named: Bool, +dir: String, defaults: R.Group) -> C.TaskIO(U32):
  do C.TaskIO<U32>:
    +exists : Bool <- Git.test("-f", path ++ "/.repo-pool-bend/pool.db")
    C.require(explicit || exists || String.is_empty(path), 2, "pool_not_found", "Use --pool PATH to create a pool with pool register.")
    Bool.pick(C.TaskIO(U32), explicit && Bool.not(exists), (do C.TaskIO<U32>:
      C.require(named, 2, "repo_required", "Supply --repo NAME for the first repository.")
      # Validate before creating anything. Recheck against the actual registry
      # after opening it in case another caller initialized it concurrently.
      checked : String <- validate(dir, defaults)
      R.require_unbound(dir)
      initialized : String <- R.init(path, "", "")
      R.open(path)
    ), Discovery.locate(path, R.open))

def register(+a: A.Args, path: String, raw: String, human: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +mode : String <- options(a)
    +dir : String <- Git.canonical(raw)
    +name : String = C.nonempty(A.get(a, "--name"), Git.basename(dir))
    C.name(name)
    usable : Bool <- Git.independent(dir)
    C.usage(usable, "Supply the root of an independent Git clone.")
    defaults : R.Group = R.new_group(A.get(a, "--base-branch"), A.get(a, "--remote"), mode)
    +db : U32 <- destination(path, A.has(a, "--pool"), A.has(a, "--repo"), dir, defaults)
    C.finally(String, (do C.TaskIO<String>:
      +repo : String <- R.auto_repo(db, A.get(a, "--repo"))
      +settings : R.Group <- R.group(db, repo, A.get(a, "--base-branch"), A.get(a, "--remote"), mode)
      id : String <- validate(dir, settings)
      result : String <- R.register(db, repo, dir, name, settings, id)
      return Bool.pick(String, human, "Registered " ++ name ++ " in " ++ repo ++ "\n" ++ F.safe(dir), result)
    ), D.close(db))

def command(+a: A.Args, path: String, words: +List<String>, human: Bool) -> C.TaskIO(String):
  match words:
    case "pool" <> Nil{}:
      do C.TaskIO<String>:
        +db : U32 <- Discovery.locate(path, R.open)
        C.finally(String, inventory(db, human), D.close(db))
    case "pool" <> "create" <> raw <> Nil{}:
      create(a, path, raw, "1", human)
    case "pool" <> "create" <> raw <> total <> Nil{}:
      create(a, path, raw, total, human)
    case "pool" <> "expand" <> "to" <> total <> Nil{}:
      expand(a, path, total, human)
    case "pool" <> "register" <> raw <> Nil{}:
      register(a, path, raw, human)
    case "pool" <> "set-sync" <> value <> Nil{}:
      set_sync(a, path, value, human)
    case _:
      C.fail(String, 2, "usage", "Run git inn help pool for usage.")

def run(+a: A.Args, path: String, words: +List<String>) -> C.TaskIO(String):
  do C.TaskIO<String>:
    tty : Bool <- C.lift(Bool, TtyOs.stdout_tty())
    Bool.pick(C.TaskIO(Unit), A.has(a, "--repo"), C.name(A.get(a, "--repo")), C.TaskIO.pure(Unit, Unit{}))
    command(a, path, words, tty && Bool.not(A.has(a, "--json")))
