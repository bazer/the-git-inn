import Base
import ./common.bend as C
import ./service.bend as S
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../storage/leases.bend as L
import ../storage/sessions.bend as B
import ../domain/pool.bend as P
import ../git/local.bend as Git

def conflict(ok: Bool) -> C.TaskIO(Unit):
  C.require(ok, 3, "session_conflict", "This session already has another task or repository. Resume it or choose another --session.")

def active(db: U32, name: String, phase: P.Phase) -> C.TaskIO(String):
  match phase:
    case P.Claimed{}:
      L.output(db, name, False{})
    case _:
      C.fail(String, 4, "session_pending", "Reservation retained. Inspect status and run git inn retry once the previous operation has stopped.")

def repeat_booking(db: U32, name: String, before: P.State, task: String) -> C.TaskIO(String):
  match before:
    case P.Free{}:
      B.stale(String)
    case P.Held{lease, phase, _}:
      do C.TaskIO<String>:
        conflict(String.eq(P.task_of(lease), task))
        active(db, name, phase)

def locked(+db: U32, +name: String, id: String, key: P.Credentials, task: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    B.verify(db, name, id, key)
    before : P.State <- L.read(db, name)
    repeat_booking(db, name, before, task)

def gated(gate: R.Gate, action: C.TaskIO(String)) -> C.TaskIO(String):
  match gate:
    case R.Refused{reason}:
      do C.TaskIO<String>:
        ignored : S.Attempt <- S.unavailable(False{}, reason)
        S.exhausted()
    case R.Opened{+handle}:
      C.finally(String, action, C.finally(Unit, D.exec(handle, "ROLLBACK"), D.close(handle)))

def location(checkout: R.Checkout) -> String:
  R.Checkout{_, path, _} = checkout
  path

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
    case B.Bound{+name, +saved, id, key, _}:
      do C.TaskIO<String>:
        conflict(String.is_empty(repo) || String.eq(repo, saved))
        checkout : R.Checkout <- R.checkout(db, name, saved)
        pool : String <- R.pool_id(db)
        gate : R.Gate <- R.gate(location(checkout), pool, name, True{})
        gated(gate, locked(db, name, id, key, task))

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
