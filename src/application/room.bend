import Base
import ../terminal/display.bend as F
import ./common.bend as C
import ../domain/pool.bend as P
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../storage/leases.bend as L
import ../storage/sessions.bend as B
import ../git/local.bend as Git
import ../git/github.bend as GitHub

def ready(+state: P.State, now: Nat) -> C.TaskIO(Unit):
  match state:
    case P.Held{_, P.Claimed{}, _}:
      C.require(Bool.not(P.stale(state, now, 3600000n)), 3, "session_stale", "Stale heartbeat. Verify ownership and run git inn resume.")
    case P.Free{}:
      B.stale(Unit)
    case _:
      C.fail(Unit, 4, "session_pending", "Reservation retained. Inspect status before retrying.")

def validate(+db: U32, session: String, name: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    count : String <- D.scalar(db, "SELECT CAST(count(*) AS TEXT) FROM sessions WHERE session=?", [session])
    C.require(String.eq(count, "1"), 3, "session_ambiguous", "Multiple bindings for this session. Inspect the pool.")
    state : P.State <- L.read(db, name)
    now : Nat <- D.now(db)
    ready(state, now)

def marker(gate: R.Gate, root: String) -> C.TaskIO(Unit):
  match gate:
    case R.Refused{_}:
      C.fail(Unit, 4, "binding_invalid", "Cannot verify the checkout and its marker.")
    case R.Opened{+handle}:
      do C.TaskIO<Unit>:
        found : String <- C.finally(String, D.scalar(handle, "SELECT root FROM location WHERE singleton=1", []), D.close(handle))
        C.require(String.eq(root, found), 4, "binding_invalid", "Marker does not match the pool root.")

def checkout(+db: U32, +path: String, name: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    canonical : Git.Output <- Git.run("realpath", ["-e", "--", path])
    C.require(String.starts_with(path, "/") && String.eq(path, Git.line(canonical)), 4, "binding_invalid", "Checkout path has changed.")
    pool : String <- R.pool_id(db)
    root : String <- D.scalar(db, "SELECT root FROM settings", [])
    gate : R.Gate <- R.gate(path, pool, name, False{})
    marker(gate, root)

def output(path_only: Bool, +path: String, report: String) -> C.TaskIO(String):
  match path_only:
    case False{}:
      C.TaskIO.pure(String, report)
    case True{}:
      do C.TaskIO<String>:
        C.require(String.eq(path, F.safe(path)), 4, "unsafe_path", "Path contains controls. Use room --json for the exact path.")
        return path

def inspect(+db: U32, +session: String, +repo: String, binding: B.Binding, path_only: Bool) -> C.TaskIO(String):
  match binding:
    case B.Missing{}:
      C.fail(String, 3, "no_session", "No booking for this session. Check the pool and --session.")
    case B.Bound{+name, +saved, id, key, _}:
      do C.TaskIO<String>:
        C.require(String.is_empty(repo) || String.eq(repo, saved), 3, "session_conflict", "Session belongs to another repository.")
        validate(db, session, name)
        +path : String <- D.scalar(db, "SELECT path FROM checkouts WHERE name=?", [name])
        checkout(db, path, name)
        +remote : String <- D.scalar(db, "SELECT remote FROM repositories WHERE name=?", [saved])
        +expected : String <- D.scalar(db, "SELECT remote_identity FROM repositories WHERE name=?", [saved])
        repository : String <- GitHub.repository(path, remote, expected, saved)
        +ref : Git.Output <- Git.git(path, ["branch", "--show-current"])
        C.require(Git.ok(ref), 4, "branch_unavailable", "Cannot read the current branch.")
        branch : String = Git.line(ref)
        checkout(db, path, name)
        # Git ran outside the pool's control. Recheck the same reservation
        # in a fresh snapshot before disclosing the path.
        D.exec(db, "COMMIT")
        D.exec(db, "BEGIN")
        B.verify(db, name, id, key)
        validate(db, session, name)
        +out : String <- D.scalar(db, "SELECT json_object('checkout',c.name,'path',c.path,'repository',?,"
          ++ "'branch',CASE WHEN instr(?2,l.token)>0 THEN '[private]' ELSE nullif(?2,'') END,'base',r.base_branch,'state','claimed') FROM checkouts c JOIN repositories r "
          ++ "ON c.repository=r.name JOIN leases l ON l.checkout=c.name WHERE c.name=? AND c.path=? AND r.name=? AND r.remote=? AND r.remote_identity=?",
          [repository, branch, name, path, saved, remote, expected])
        C.require(Bool.not(String.is_empty(out)), 3, "session_changed", "Checkout changed during lookup.")
        output(path_only, path, out)

def lookup(+db: U32, +session: String, repo: String, path_only: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    D.exec(db, "PRAGMA query_only=ON")
    D.exec(db, "BEGIN")
    binding : B.Binding <- B.lookup(db, session)
    inspect(db, session, repo, binding, path_only)

def run(db: U32, session: String, repo: String) -> C.TaskIO(String):
  lookup(db, session, repo, False{})

def summary(fields: List<String>) -> String:
  match fields:
    case name <> repo <> branch <> +path <> Nil{}:
      +clean = F.safe(path)
      location = Bool.pick(String, String.eq(clean, path), clean, "Path contains controls. Use room --json for the exact path.")
      F.safe(name) ++ "  " ++ F.safe(repo) ++ "  " ++ F.safe(branch) ++ "\n" ++ location
    case _:
      "Cannot display room. Use room --json."

def display(+db: U32, session: String, +path_only: Bool, json: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +report : String <- lookup(db, session, "", path_only)
    Bool.pick(C.TaskIO(String), path_only || json, C.TaskIO.pure(String, report), (do C.TaskIO<String>:
      fields : List<String> <- D.row(db, "SELECT ?1->>'checkout',?1->>'repository',coalesce(?1->>'branch','detached HEAD'),?1->>'path'", [report], 4n)
      return summary(fields)
    ))
