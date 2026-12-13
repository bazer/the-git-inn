import Base
import ./common.bend as C
import ./recovery.bend as Recovery
import ./service.bend as S
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../storage/leases.bend as L
import ../storage/sessions.bend as B
import ../domain/phase.bend as Phase
import ../domain/readiness.bend as G
import ../domain/pool.bend as P
import ../git/local.bend as Git

def conflict(ok: Bool) -> C.TaskIO(Unit):
  C.require(ok, 3, "session_conflict", "This session already has another task or repository. Resume it or choose another --session.")

type Action is Data:
  Repeat{task: String}
  Resume{}
  ReturnRoom{}
  RetrySaved{operation: String}

def apply(+db: U32, +name: String, +path: String, config: G.Config, id: String, +key: P.Credentials,
          +job: S.Job, before: P.State) -> C.TaskIO(String):
  do C.TaskIO<String>:
    initial : P.Decision = S.decide(job, before, key, 0n, True{})
    result : S.Attempt <- S.start(db, name, path, config, key, job, id, False{}, initial)
    S.resolve(result, _ => S.exhausted())

def active(+db: U32, name: String, +path: String, config: G.Config, id: String, key: P.Credentials,
           before: P.State, action: Action) -> C.TaskIO(String):
  match action:
    case Repeat{_}:
      L.output(db, name, False{})
    case RetrySaved{op}:
      do C.TaskIO<String>:
        idle : Git.Output <- Git.run("flock", ["-n", R.marker(path), "true"])
        C.require(Git.ok(idle), 3, "busy", "Cannot confirm Git has stopped. Inspect the previous operation before retrying.")
        job : S.Job = Bool.pick(S.Job, String.eq(op, "claim"), S.Resume{""}, S.Release{})
        apply(db, name, path, config, id, key, job, before)
    case ReturnRoom{}:
      apply(db, name, path, config, id, key, S.Release{}, before)
    case Resume{}:
      do C.TaskIO<String>:
        ref : Git.Output <- Git.git(path, ["symbolic-ref", "--quiet", "HEAD"])
        branch : String = String.drop(Git.line(ref), 11n)
        json : String <- apply(db, name, path, config, id, key, S.Heartbeat{}, before)
        D.scalar(db, "SELECT json_set(?, '$.branch', nullif(?,''))", [json, branch])

def check_task(action: Action, lease: P.Lease) -> C.TaskIO(Unit):
  match action:
    case Repeat{task}:
      conflict(String.eq(P.task_of(lease), task))
    case _:
      C.TaskIO.pure(Unit, Unit{})

def require_claimed(db: U32, name: String, phase: P.Phase) -> C.TaskIO(Unit):
  match phase:
    case P.Claimed{}:
      C.TaskIO.pure(Unit, Unit{})
    case _:
      do C.TaskIO<Unit>:
        json : String <- L.output(db, name, False{})
        C.abort(Unit, 4, "{\"error\":{\"code\":\"session_pending\",\"message\":\"Reservation retained. Inspect status and "
          ++ "run git inn retry once the previous operation has stopped.\",\"details\":{\"reservation\":" ++ json ++ "}}}")

def allowed(db: U32, name: String, action: Action, phase: P.Phase) -> C.TaskIO(Unit):
  match action:
    case RetrySaved{+op}:
      do C.TaskIO<Unit>:
        C.require(C.contains(["claim", "release"], op), 3, "nothing_pending", "No operation to retry. Run git inn resume.")
        C.require(String.eq(Phase.operation(phase), op), 3, "operation_changed", "Pending operation changed. Inspect status.")
    case _:
      require_claimed(db, name, phase)

def proceed(+db: U32, +name: String, path: String, config: G.Config, id: String, key: P.Credentials,
            +before: P.State, +action: Action) -> C.TaskIO(String):
  match before:
    case P.Free{}:
      B.stale(String)
    case P.Held{lease, phase, _}:
      do C.TaskIO<String>:
        check_task(action, lease)
        allowed(db, name, action, phase)
        active(db, name, path, config, id, key, before, action)

def locked(+db: U32, checkout: R.Checkout, +id: String, +key: P.Credentials, action: Action) -> C.TaskIO(String):
  R.Checkout{+name, path, config} = checkout
  do C.TaskIO<String>:
    B.verify(db, name, id, key)
    before : P.State <- L.read(db, name)
    proceed(db, name, path, config, id, key, before, action)

def gated(db: U32, name: String, path: String, gate: R.Gate, action: C.TaskIO(String)) -> C.TaskIO(String):
  match gate:
    case R.Refused{reason}:
      Recovery.guard(String, db, name, path, True{}, (do C.TaskIO<String>:
        ignored : S.Attempt <- S.unavailable(False{}, reason)
        S.exhausted()
      ))
    case R.Opened{+handle}:
      C.finally(String, Recovery.guard(String, db, name, path, True{}, action), C.finally(Unit, D.exec(handle, "ROLLBACK"), D.close(handle)))

def location(checkout: R.Checkout) -> String:
  R.Checkout{_, path, _} = checkout
  path

def existing(+db: U32, +repo: String, action: Action, binding: B.Binding) -> C.TaskIO(String):
  match binding:
    case B.Missing{}:
      C.fail(String, 3, "no_session", "No booking for this session. Check the pool and --session or run git inn book.")
    case B.Bound{+name, +saved, id, key, _}:
      do C.TaskIO<String>:
        conflict(String.is_empty(repo) || String.eq(repo, saved))
        +checkout : R.Checkout <- R.checkout(db, name, saved)
        pool : String <- R.pool_id(db)
        gate : R.Gate <- R.gate(location(checkout), pool, name, True{})
        gated(db, name, location(checkout), gate, locked(db, checkout, id, key, action))

def run(+db: U32, session: String, repo: String, action: Action) -> C.TaskIO(String):
  do C.TaskIO<String>:
    binding : B.Binding <- B.lookup(db, session)
    existing(db, repo, action, binding)

def operation(binding: B.Binding) -> String:
  match binding:
    case B.Missing{}:
      ""
    case B.Bound{_, _, _, _, op}:
      op

def retry(+db: U32, session: String, repo: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +binding : B.Binding <- B.lookup(db, session)
    existing(db, repo, RetrySaved{operation(binding)}, binding)

def book_or_repeat(+db: U32, +session: String, +repo: String, task: String, binding: B.Binding) -> C.TaskIO(String):
  match binding:
    case B.Missing{}:
      do C.TaskIO<String>:
        held : String <- D.scalar(db, "SELECT checkout FROM leases WHERE owner=? LIMIT 1", [session])
        C.require(String.is_empty(held), 3, "session_changed", "Existing reservation without a binding. Inspect status.")
        +selected : String <- R.auto_repo(db, repo)
        +id : String <- D.random_id()
        token : String <- D.random_id()
        S.request(db, "auto", selected, "", P.Credentials{session, token}, S.Book{id, task, selected})
    case saved:
      existing(db, repo, Repeat{task}, saved)

# Serialize identical bookings before candidate selection, without holding a
# pool writer transaction during Git. Keep the lock inode stable across calls.
def book(+db: U32, +session: String, repo: String, +task: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    C.usage(P.present(task), "Supply a task for book.")
    root : String <- D.scalar(db, "SELECT root FROM settings", [])
    hash : Git.Output <- Git.process("sha256sum", [], session, 15000)
    +hex : String = String.take(Git.line(hash), 64n)
    C.require(Nat.is_eq(String.length(hex), 64n), 1, "lock_failed", "Cannot determine session lock.")
    +lock : U32 <- R.connect(root ++ "/.repo-pool-bend/session-" ++ hex ++ ".db")
    C.finally(String, (do C.TaskIO<String>:
      D.exec(lock, "BEGIN IMMEDIATE")
      binding : B.Binding <- B.lookup(db, session)
      book_or_repeat(db, session, repo, task, binding)
    ), D.close(lock))
