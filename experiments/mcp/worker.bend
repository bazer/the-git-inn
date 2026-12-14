import Base
import ./target.bend as Target
import ../../src/application/common.bend as C
import ../../src/application/room.bend as Room
import ../../src/application/sessions.bend as Sessions
import ../../src/domain/pool.bend as P
import ../../src/storage/db.bend as D
import ../../src/storage/registry.bend as R
import ../../src/storage/schema.bend as Schema

# Only the trusted parent supplies these fields. An empty task means read-only.
type Worker is Data:
  Worker{root: String, pool: String, repo: String, session: String, task: String}

def writable(worker: Worker) -> Bool:
  Worker{_, _, _, _, task} = worker
  P.present(task)

def identity(+db: U32, root: String, repo: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    version : String <- Schema.version(db)
    C.usage(String.eq(version, Schema.latest()), "Use a current pool.")
    +id : String <- D.scalar(db, "SELECT id FROM settings WHERE root=? AND EXISTS(SELECT 1 FROM repositories WHERE name=?)", [root, repo])
    C.usage(P.present(id), "Invalid pool or repository.")
    return id

def bind(+root: String, +repo: String, +session: String, task: String) -> C.TaskIO(Worker):
  do C.TaskIO<Worker>:
    C.usage(String.starts_with(root, "/") && P.present(repo) && P.present(session), "Missing binding.")
    +db : U32 <- R.open(root)
    id : String <- C.finally(String, identity(db, root, repo), D.close(db))
    return Worker{root, id, repo, session, task}

def configure(args: List<String>) -> C.TaskIO(Worker):
  match args:
    case "--pool" <> root <> "--repo" <> repo <> "--session" <> session <> Nil{}:
      bind(root, repo, session, "")
    case "--pool" <> root <> "--repo" <> repo <> "--session" <> session <> "--allow-mutations" <> +task <> Nil{}:
      do C.TaskIO<Worker>:
        C.usage(P.present(task), "Missing task.")
        bind(root, repo, session, task)
    case _:
      C.fail(Worker, 2, "usage", "Invalid binding.")

# A current schema enforces uniqueness. Also fail closed if a damaged
# sessions table would let the session service read an arbitrary row.
def unique(+db: U32, session: String, table: String) -> C.TaskIO(Unit):
  match table:
    case "":
      C.TaskIO.pure(Unit, Unit{})
    case _:
      do C.TaskIO<Unit>:
        count : String <- D.scalar(db, "SELECT CAST(count(*) AS TEXT) FROM sessions WHERE session=?", [session])
        C.require(C.contains(["0", "1"], count), 3, "session_ambiguous", "Ambiguous session.")

# Never forward a command's lease, recovery details or diagnostics.
def action(db: U32, session: String, repo: String, task: String, name: String) -> C.TaskIO(String):
  match name:
    case "book_room":
      Sessions.book(db, session, repo, task)
    case "resume_room":
      Sessions.run(db, session, repo, Sessions.Resume{})
    case "leave_room":
      Sessions.run(db, session, repo, Sessions.ReturnRoom{})
    case _:
      C.fail(String, 2, "usage", "Unknown operation.")

def dispatch(+db: U32, +session: String, +repo: String, +task: String, +name: String) -> C.TaskIO(String):
  match name:
    case "checkout_target":
      Target.run(db, session, repo)
    case "current_room":
      Room.run(db, session, repo)
    case "pool_status":
      do C.TaskIO<String>:
        room : String <- Room.run(db, session, repo)
        D.scalar(db, "SELECT json_object('checkout',json_extract(?1,'$.checkout'),'state',json_extract(?1,'$.state'),'branch',json_extract(?1,'$.branch'))", [room])
    case "pool_maintenance":
      do C.TaskIO<String>:
        room : String <- Room.run(db, session, repo)
        D.scalar(db, "SELECT json_object('checkout',json_extract(?,'$.checkout'),'reason','reserved','candidates',json('[]'))", [room])
    case _:
      do C.TaskIO<String>:
        C.usage(P.present(task), "Read-only.")
        table : String <- D.scalar(db, "SELECT name FROM sqlite_master WHERE type='table' AND name='sessions'", [])
        unique(db, session, table)
        ignored : String <- action(db, session, repo, task, name)
        return Bool.pick(String, String.eq(name, "leave_room"), "{\"state\":\"free\"}", "{\"state\":\"claimed\"}")

def run(worker: Worker, name: String) -> C.TaskIO(String):
  Worker{+root, pool, +repo, session, task} = worker
  do C.TaskIO<String>:
    +db : U32 <- R.open(root)
    C.finally(String, (do C.TaskIO<String>:
      id : String <- identity(db, root, repo)
      C.usage(String.eq(pool, id), "Pool changed.")
      dispatch(db, session, repo, task, name)
    ), D.close(db))
