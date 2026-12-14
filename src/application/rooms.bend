import Base
import ./common.bend as C
import ./views.bend as V
import ../cli/args.bend as A
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../git/local.bend as Git
import ../git/remote.bend as Remote
import ../git/sync.bend as Sync
import ../domain/readiness.bend as G

def count(a: A.Args) -> C.TaskIO(Nat):
  do C.TaskIO<Nat>:
    +raw : String <- A.required(a, "--rooms")
    C.usage(Nat.is_le(String.length(raw), 4n) && List.all(~&2, ~Char, ~Char.is_digit, String.to_list(raw)), "Use --rooms 1 to 1000.")
    +n : Nat <- C.number(Nat.read(raw))
    C.usage(Nat.is_gt(n, 0n) && Nat.is_le(n, 1000n), "Use --rooms 1 to 1000.")
    return n

# Never copy embedded credentials into new remotes or derive names from them.
def safe(+url: String) -> Bool:
  Bool.not(String.is_empty(url) || String.starts_with(url, "-") || String.contains(url, "\n")
    || String.contains(url, "\r") || String.contains(url, "?") || String.contains(url, "#")
    || (String.contains(url, "://") && String.contains(url, "@")))

def validate_source(url: String) -> C.TaskIO(Unit):
  C.usage(safe(url), "Supply a source without credentials, query or fragment. Use a Git credential helper.")

def source(+url: String, path: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    validate_source(url)
    prefix : String = Remote.prefix(String.split(url, ':'))
    Bool.pick(C.TaskIO(String), String.is_empty(prefix), Remote.normalize(url, path, ""), C.TaskIO.pure(String, url))

def default_name(url: String) -> String:
  +name = Git.basename(url)
  +length = String.length(name)
  Bool.pick(String, String.eq(String.drop(name, Nat.sub(length, 4n)), ".git"), String.take(name, Nat.sub(length, 4n)), name)

# A private receipt ties a published directory to the exact staged clone.
# Never inspect an arbitrary directory with Git just because its name fits.
def snapshot_head(snapshot: G.Snapshot) -> String:
  G.Snapshot{git, _} = snapshot
  Sync.base_head(git)

def fingerprint(+path: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    files : Git.Output <- Git.run("stat", ["-c", "%d:%i", "--", path, path ++ "/.git", R.marker(path)])
    return Git.text(files)

def prepare(+db: U32, repo: String, +name: String, +stage: String, head: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    +nonce : String <- D.random_id()
    +gate : U32 <- R.connect(R.marker(stage))
    C.finally(Unit, (do C.TaskIO<Unit>:
      D.exec(gate, "BEGIN IMMEDIATE")
      R.bind_checkout(db, gate, name)
      D.exec(gate, "CREATE TABLE publication(nonce TEXT NOT NULL)")
      D.execute(gate, "INSERT INTO publication VALUES(?)", [nonce])
      D.exec(gate, "COMMIT")
    ), D.close(gate))
    +files : String <- fingerprint(stage)
    C.require(Bool.not(String.is_empty(files)), 4, "stage_failed", "Cannot identify staged clone.")
    D.execute(db, "INSERT OR REPLACE INTO pending_rooms(name,repository,files,nonce,head) VALUES(?,?,?,?,?)",
      [name, repo, files, nonce, head])

def verified(outcome: G.Outcome) -> G.Check:
  G.Outcome{check, _} = outcome
  check

def register(+db: U32, +repo: String, +name: String, +path: String, +cfg: G.Config) -> C.TaskIO(String):
  do C.TaskIO<String>:
    files : String <- fingerprint(path)
    +nonce : String <- D.scalar(db, "SELECT nonce FROM pending_rooms WHERE name=? AND repository=? AND files=?", [name, repo, files])
    C.require(Bool.not(String.is_empty(nonce)), 4, "path_conflict", "Room path already exists without a matching publication. Inspect it before retrying.")
    usable : Bool <- R.accessible(path)
    C.require(usable, 4, "path_conflict", "Published checkout or marker changed. Inspect the preserved path.")
    +gate : U32 <- R.connect(R.marker(path))
    C.finally(String, (do C.TaskIO<String>:
      D.exec(gate, "BEGIN IMMEDIATE")
      id : String <- R.pool_id(db)
      ours : Bool <- R.belongs(gate, id, name)
      C.require(ours, 4, "path_conflict", "Published checkout binding changed. Inspect the preserved path.")
      root : String <- D.scalar(db, "SELECT root FROM settings", [])
      valid : String <- D.scalar(gate, "SELECT 'yes' FROM publication,location WHERE nonce=? AND root=?", [nonce, root])
      C.require(String.eq(valid, "yes"), 4, "path_conflict", "Published checkout identity changed. Inspect the preserved path.")
      head : String <- D.scalar(db, "SELECT head FROM pending_rooms WHERE name=?", [name])
      snapshot : G.Snapshot <- Sync.inspect(path, cfg)
      check : G.Check = verified(G.verify(snapshot, cfg, head))
      C.require(G.ok(check), 4, "publication_changed", "Check local work, base and remote at the preserved path before retrying.")
      # The marker stays locked. No Git operation runs under the pool writer.
      D.exec(db, "BEGIN IMMEDIATE")
      D.execute(db, "INSERT INTO checkouts(name,repository,path) VALUES(?,?,?)", [name, repo, path])
      D.execute(db, "DELETE FROM pending_rooms WHERE name=?", [name])
      D.exec(db, "COMMIT")
      return path
    ), D.close(gate))

# Clone in a unique private directory. An interrupted Git process can only
# write to its own staging directory. Never reuse or remove a failed clone.
def publish(db: U32, repo: String, +root: String, name: String, path: String, url: String, config: G.Config) -> C.TaskIO(Unit):
  G.Config{+base, +remote, identity} = config
  do C.TaskIO<Unit>:
    temp : Git.Output <- Git.run("mktemp", ["-d", "--", root ++ "/.repo-pool-bend/clone.XXXXXXXX"])
    +stage : String = Git.line(temp)
    C.require(Bool.not(String.is_empty(stage)), 4, "stage_failed", "Cannot create a private clone directory.")
    cloned : Git.Output <- Git.git_timeout(root, ["clone", "--quiet", "--no-local", "--no-recurse-submodules",
      "--origin", remote, "--branch", base, "--", url, stage], 120000)
    C.require(Git.ok(cloned), 4, "clone_failed", "Clone failed. Check source, branch and access, then retry.")
    +cfg : G.Config = G.Config{base, remote, identity}
    +snapshot : G.Snapshot <- Sync.inspect(stage, cfg)
    C.require(G.ok(G.ready(snapshot, cfg)), 4, "clone_invalid", "Clone failed base, tracking or remote checks.")
    prepare(db, repo, name, stage, snapshot_head(snapshot))
    moved : Git.Output <- Git.run("mv", ["-Tn", "--", stage, path])
    left : Bool <- Git.test("-e", stage)
    C.require(Git.ok(moved) && Bool.not(left), 4, "path_conflict", "Cannot publish clone without overwriting existing files.")

def add(+db: U32, +repo: String, +root: String, +name: String, url: String, +config: G.Config) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +path : String = root ++ "/" ++ name
    exists : Bool <- Git.test("-e", path)
    link : Bool <- Git.test("-L", path)
    C.require(Bool.not(link), 4, "path_conflict", "Room path is a symbolic link. Inspect the destination before retrying.")
    Bool.pick(C.TaskIO(Unit), exists, C.TaskIO.pure(Unit, Unit{}), publish(db, repo, root, name, path, url, config))
    register(db, repo, name, path, config)

# Keep the original error and include progress from earlier committed rooms.
# A failing registration may have an open pool transaction, so use the
# count from before this attempt and leave rollback to connection cleanup.
def progress(db: U32, total: Nat, added: String, path: String, result: Result<&1, &1, C.Problem, String>) -> C.TaskIO(String):
  match result:
    case Done{created}:
      D.scalar(db, "SELECT json_insert(?,'$[#]',?)", [added, created])
    case Fail{C.Diagnostic{status, message}}:
      do C.TaskIO<String>:
        error : String <- D.scalar(db, "SELECT json_set(?,'$.error.details',json_object('path',?,'total',CAST(? AS INTEGER),'added',json(?)))",
          [message, path, Nat.show(total), added])
        C.abort(String, status, error)
    case Fail{other}:
      C.reject(String, other)

def grow(fuel: Nat, +db: U32, +repo: String, +root: String, +url: String, +config: G.Config,
         +target: Nat, +index: Nat, +added: String) -> C.TaskIO(String):
  match fuel:
    case 0n:
      C.fail(String, 3, "busy", "Registration changed during setup. Retry.")
    case 1n+rest:
      do C.TaskIO<String>:
        total : String <- D.scalar(db, "SELECT CAST(count(*) AS TEXT) FROM checkouts WHERE repository=?", [repo])
        +n : Nat <- C.number(Nat.read(total))
        Bool.pick(C.TaskIO(String), Nat.is_ge(n, target), C.TaskIO.pure(String, added),
          (do C.TaskIO<String>:
            +name : String = "repo-" ++ Nat.show(index)
            # A missing registered directory may have a custom checkout name.
            # Its path stays reserved even while status reports unavailable.
            found : String <- D.scalar(db, "SELECT name FROM checkouts WHERE name=? OR path=? LIMIT 1", [name, root ++ "/" ++ name])
            next : String <- Bool.pick(C.TaskIO(String), String.is_empty(found), (do C.TaskIO<String>:
              result : Result<&1, &1, C.Problem, String> <- C.lift(Result<&1, &1, C.Problem, String>,
                add(db, repo, root, name, url, config))
              progress(db, n, added, root ++ "/" ++ name, result)
            ), C.TaskIO.pure(String, added))
            grow(rest, db, repo, root, url, config, target, Nat.add(index, 1n), next)
          ))

def report(+db: U32, +repo: String, added: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +state : String <- V.status(db, repo, False{}, 60n, False{})
    +issues : String <- V.health(db, state)
    +ok : Bool = String.eq(issues, "[]")
    result : String <- D.scalar(db, "SELECT json_object('repository',r.name,'root',s.root,'base_branch',base_branch,"
      ++ "'sync_mode',sync_mode,'remote',remote,'total',json_array_length(?1),'added',json(?2),"
      ++ "'paths',json((SELECT json_group_array(value->>'path') FROM json_each(?1))),"
      ++ "'unavailable',json((SELECT json_group_array(value->>'checkout') FROM json_each(?1) WHERE value->>'status'='unavailable' OR value->>'note' IN ('unavailable','binding_incomplete','binding_changed','busy'))),"
      ++ "'healthy',json(?3),'issues',json(?4),'next',CASE WHEN ?3='true' THEN 'Book a room with git inn book TASK --repo '||r.name "
      ++ "ELSE 'Inspect git inn status --details and resolve the reported issues.' END) "
      ++ "FROM repositories r,settings s WHERE r.name=?5", [state, added, Bool.pick(String, ok, "true", "false"), issues, repo])
    V.diagnosis(result, ok)

# Only a new, empty repository may establish its source. In particular,
# setup cannot silently rebind an existing untracked local-only collection.
def provision(+db: U32, +repo: String, +root: String, +url: String, base: String, remote: String, +n: Nat) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +digest : String <- Remote.digest(url, root, True{})
    C.usage(Bool.not(String.is_empty(digest)), "Cannot identify clone source.")
    D.execute(db, "UPDATE repositories SET remote_identity=? WHERE name=? AND remote_identity='' "
      ++ "AND NOT EXISTS(SELECT 1 FROM checkouts WHERE repository=repositories.name)", [digest, repo])
    expected : String <- D.scalar(db, "SELECT remote_identity FROM repositories WHERE name=?", [repo])
    C.require(String.eq(expected, digest), 2, "remote_mismatch", "Source does not match the repository binding.")
    D.exec(db, "CREATE TABLE IF NOT EXISTS pending_rooms(name TEXT PRIMARY KEY,repository TEXT NOT NULL,files TEXT NOT NULL,nonce TEXT NOT NULL,head TEXT NOT NULL)")
    registered : String <- D.scalar(db, "SELECT CAST(count(*) AS TEXT) FROM checkouts", [])
    size : Nat <- C.number(Nat.read(registered))
    # Each registration can occupy two different indexes via name and path.
    # Allow one final iteration to observe that the target has been reached.
    added : String <- grow(Nat.add(1n, Nat.add(Nat.mul(2n, size), n)), db, repo, root, url, G.Config{base, remote, digest}, n, 0n, "[]")
    report(db, repo, added)

# A separate SQLite file serializes room creation across processes. Git
# operations never hold a pool database write transaction.
def serialized(root: String, action: C.TaskIO(String)) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +gate : U32 <- R.connect(root ++ "/.repo-pool-bend/rooms.db")
    C.finally(String, (do C.TaskIO<String>:
      D.exec(gate, "BEGIN IMMEDIATE")
      action
    ), D.close(gate))

def setup(+a: A.Args, path: String, raw: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    A.only(a, ["--rooms", "--repo", "--base-branch", "--remote", "--sync"])
    n : Nat <- count(a)
    cwd : String <- Git.canonical(".")
    +url : String <- source(raw, cwd)
    +repo : String = C.nonempty(A.get(a, "--repo"), default_name(url))
    +remote : String = C.nonempty(A.get(a, "--remote"), "origin")
    +base : String = C.nonempty(A.get(a, "--base-branch"), "main")
    +mode : String = C.nonempty(A.get(a, "--sync"), "on-claim")
    C.name(repo)
    C.name(remote)
    Git.validate_branch(base)
    Git.validate_branch(remote)
    C.usage(C.contains(["both", "none", "on-claim", "ff-only"], mode), "Use --sync both, on-claim or none.")
    +destination : String = C.nonempty(path, repo)
    destination_path : Git.Output <- Git.run("realpath", ["-m", "--", destination])
    C.usage(Bool.not(String.eq(Git.line(destination_path), url)), "Choose a --pool directory separate from the source.")
    initialized : String <- R.init(destination, "", "")
    +root : String <- Git.canonical(destination)
    +db : U32 <- R.open(root)
    C.finally(String, serialized(root, (do C.TaskIO<String>:
      settings : String <- R.repo_add(db, repo, base, remote, mode)
      provision(db, repo, root, url, base, remote, n)
    )), D.close(db))
