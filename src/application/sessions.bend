import Base
import ./digest.bend as Digest
import ./common.bend as C
import ./recovery.bend as Recovery
import ./service.bend as S
import ./return.bend as Return
import ../storage/db.bend as D
import ../storage/schema.bend as Schema
import ../storage/registry.bend as R
import ../storage/leases.bend as L
import ../storage/sessions.bend as B
import ../domain/session.bend as M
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

def apply(+db: U32, +name: String, +target: Return.Target, config: G.Config, id: String, +key: P.Credentials,
          +job: S.Job, before: P.State) -> C.TaskIO(String):
  do C.TaskIO<String>:
    initial : P.Decision = S.decide(job, before, key, 0n, True{})
    result : S.Attempt <- S.start(db, name, target, config, key, job, id, False{}, initial)
    S.resolve(result, _ => S.exhausted())

def pending(+db: U32, name: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    json : String <- L.output(db, name, False{})
    C.abort(String, 4, "{\"error\":{\"code\":\"session_pending\",\"message\":\"Reservation retained. Inspect status and "
      ++ "run git inn retry once the previous operation has stopped.\",\"details\":{\"reservation\":" ++ json ++ "}}}")

def repeat_booking(db: U32, name: String, decision: M.Booking) -> C.TaskIO(String):
  match decision:
    case M.Reuse{}:
      L.output(db, name, False{})
    case M.Conflict{}:
      C.fail(String, 3, "session_conflict", "This session already has another task or repository. Resume it or choose another --session.")
    case M.Interrupted{_}:
      pending(db, name)
    case _:
      B.stale(String)

def execute(+db: U32, name: String, +target: Return.Target, config: G.Config, id: String, key: P.Credentials,
            before: P.State, expected: String, plan: M.Plan) -> C.TaskIO(String):
  match plan:
    case M.Denied{}:
      B.stale(String)
    case M.NeedsRetry{_}:
      pending(db, name)
    case M.NothingPending{}:
      C.fail(String, 3, "nothing_pending", "No operation to retry. Run git inn resume.")
    case M.Recover{op}:
      do C.TaskIO<String>:
        +release : Bool = S.is_release(op)
        direction : String = Bool.pick(String, release, "release", "claim")
        C.require(String.eq(direction, expected), 3, "operation_changed", "Pending operation changed. Inspect status.")
        idle : Git.Output <- Git.run("flock", ["-n", R.marker(Return.location(target)), "true"])
        C.require(Git.ok(idle), 3, "busy", "Cannot confirm Git has stopped. Inspect the previous operation before retrying.")
        job : S.Job = Bool.pick(S.Job, release, S.RetryRelease{}, S.Resume{""})
        apply(db, name, target, config, id, key, job, before)
    case M.Return{}:
      apply(db, name, target, config, id, key, S.Release{}, before)
    case M.Refresh{}:
      do C.TaskIO<String>:
        ref : Git.Output <- Git.git(Return.location(target), ["symbolic-ref", "--quiet", "HEAD"])
        branch : String = String.drop(Git.line(ref), 11n)
        json : String <- apply(db, name, target, config, id, key, S.Heartbeat{}, before)
        D.scalar(db, "SELECT json_set(?, '$.branch', nullif(?,''))", [json, branch])

def proceed(db: U32, name: String, target: Return.Target, config: G.Config, id: String, key: P.Credentials,
            before: P.State, caller: M.SessionKey, s: M.Snapshot, repo: String, action: Action) -> C.TaskIO(String):
  match action:
    case Repeat{task}:
      repeat_booking(db, name, M.book(caller, Some{s}, repo, task))
    case Resume{}:
      execute(db, name, target, config, id, key, before, "", M.plan(caller, s, M.Resume{}))
    case ReturnRoom{}:
      execute(db, name, target, config, id, key, before, "", M.plan(caller, s, M.LeaveRoom{}))
    case RetrySaved{op}:
      execute(db, name, target, config, id, key, before, op, M.plan(caller, s, M.Retry{}))

def returning(action: Action) -> Bool:
  match action:
    case ReturnRoom{}:
      True{}
    case RetrySaved{"release"}:
      True{}
    case _:
      False{}

def locked(+db: U32, +target: Return.Target, checkout: R.Checkout, +id: String, +key: P.Credentials, repo: String, +action: Action) -> C.TaskIO(String):
  R.Checkout{+name, _, config} = checkout
  do C.TaskIO<String>:
    Return.acquired(target, returning(action))
    +before : P.State <- L.read(db, name)
    caller : M.SessionKey <- B.caller(db, P.owner(key))
    s : M.Snapshot <- B.snapshot(db, name, id, key, before)
    proceed(db, name, target, config, id, key, before, caller, s, repo, action)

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

def filter_repo(action: Action, repo: String, saved: String) -> C.TaskIO(Unit):
  match action:
    case Repeat{_}:
      C.TaskIO.pure(Unit, Unit{})
    case _:
      conflict(String.eq(repo, saved))

def existing(+db: U32, repo: String, +action: Action, binding: B.Binding) -> C.TaskIO(String):
  match binding:
    case B.Missing{}:
      C.fail(String, 3, "no_session", "No booking for this session. Check the pool and --session or run git inn book.")
    case B.Bound{+name, +saved, id, key, _}:
      do C.TaskIO<String>:
        +selected : String = C.nonempty(repo, saved)
        filter_repo(action, selected, saved)
        +checkout : R.Checkout <- R.checkout(db, name, saved)
        pool : String <- R.pool_id(db)
        target : Return.Target <- Return.capture(location(checkout), returning(action))
        gate : R.Gate <- R.gate(location(checkout), pool, name, True{})
        gated(db, name, location(checkout), gate, locked(db, target, checkout, id, key, selected, action))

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

def book_or_repeat(+db: U32, +session: String, repo: String, +task: String, binding: B.Binding) -> C.TaskIO(String):
  match binding:
    case B.Missing{}:
      do C.TaskIO<String>:
        +selected : String <- R.auto_repo(db, repo)
        B.require_search(db, session, selected, task)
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
    Schema.ensure(db)
    root : String <- D.scalar(db, "SELECT root FROM settings", [])
    hex : String = Digest.sum(session)
    +lock : U32 <- R.connect(root ++ "/.repo-pool-bend/session-" ++ hex ++ ".db")
    C.finally(String, (do C.TaskIO<String>:
      D.exec(lock, "BEGIN IMMEDIATE")
      binding : B.Binding <- B.lookup(db, session)
      book_or_repeat(db, session, repo, task, binding)
    ), D.close(lock))
