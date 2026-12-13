import Base
import ../application/common.bend as C
import ../domain/pool.bend as P
import ../domain/session.bend as M
import ./db.bend as D
import ./leases.bend as L

# Optional extension of a v4 pool. The FK also cleans up on explicit
# release by a client that knows only about leases. Never repair mismatches
# by copying fresh credentials out of the current occupant's lease.
type Binding is Data:
  Missing{}
  Bound{checkout: String, repo: String, id: String, key: P.Credentials, operation: String}

def save(+db: U32, name: String, repo: String, id: String, key: P.Credentials) -> C.TaskIO(Unit):
  P.Credentials{+owner, token} = key
  do C.TaskIO<Unit>:
    D.exec(db, "CREATE TABLE IF NOT EXISTS sessions(session TEXT PRIMARY KEY NOT NULL, "
      ++ "pool_id TEXT NOT NULL, root TEXT NOT NULL, repository TEXT NOT NULL, checkout TEXT NOT NULL UNIQUE, "
      ++ "reservation_id TEXT NOT NULL UNIQUE REFERENCES leases(reservation_id) ON DELETE CASCADE, "
      ++ "owner TEXT NOT NULL, token TEXT NOT NULL)")
    D.execute(db, "INSERT INTO sessions SELECT ?1,s.id,s.root,?2,?3,?4,?1,?5 FROM settings s "
      ++ "JOIN checkouts c ON c.name=?3 AND c.repository=?2", [owner, repo, name, id, token])
    L.one_change(db)

def stale(-A: Type) -> C.TaskIO(A):
  C.fail(A, 3, "session_changed", "Session no longer matches the reservation. Inspect status before continuing.")

def decode(row: List<String>) -> C.TaskIO(Binding):
  match row:
    case Nil{}:
      C.TaskIO.pure(Binding, Missing{})
    case name <> repo <> id <> owner <> token <> op <> "yes" <> Nil{}:
      C.TaskIO.pure(Binding, Bound{name, repo, id, P.Credentials{owner, token}, op})
    case _:
      stale(Binding)

def read(db: U32, session: String, exists: String) -> C.TaskIO(Binding):
  match exists:
    case "":
      C.TaskIO.pure(Binding, Missing{})
    case _:
      do C.TaskIO<Binding>:
        row : List<String> <- D.row(db, "SELECT b.checkout,b.repository,b.reservation_id,b.owner,b.token,coalesce(l.operation,''),"
          ++ "CASE WHEN b.pool_id=s.id AND b.root=s.root AND b.repository=c.repository AND b.session=b.owner "
          ++ "AND b.reservation_id=l.reservation_id AND b.owner=l.owner AND b.token=l.token THEN 'yes' ELSE 'no' END "
          ++ "FROM sessions b LEFT JOIN settings s ON s.singleton=1 LEFT JOIN checkouts c ON c.name=b.checkout "
          ++ "LEFT JOIN leases l ON l.checkout=b.checkout WHERE b.session=?", [session], 7n)
        decode(row)

# A read-only lookup can also run before the first booking.
def lookup(+db: U32, session: String) -> C.TaskIO(Binding):
  do C.TaskIO<Binding>:
    exists : String <- D.scalar(db, "SELECT name FROM sqlite_master WHERE type='table' AND name='sessions'", [])
    read(db, session, exists)

def matches(binding: Binding, name: String, id: String, key: P.Credentials) -> Bool:
  match binding:
    case Bound{checkout, _, saved, stored, _}:
      String.eq(name, checkout) && String.eq(id, saved) && P.matches(stored, key)
    case Missing{}:
      False{}

def verify(db: U32, name: String, id: String, +key: P.Credentials) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    current : Binding <- lookup(db, P.owner(key))
    Bool.pick(C.TaskIO(Unit), matches(current, name, id, key), C.TaskIO.pure(Unit, Unit{}), stale(Unit))

def caller(db: U32, session: String) -> C.TaskIO(M.SessionKey):
  do C.TaskIO<M.SessionKey>:
    root : String <- D.scalar(db, "SELECT root FROM settings", [])
    return M.SessionKey{root, session}

def assemble(row: List<String>, name: String, id: String, key: P.Credentials, state: P.State) -> C.TaskIO(M.Snapshot):
  match row:
    case root <> session <> repo <> checkout <> actual <> Nil{}:
      saved : M.Binding = M.Binding{M.SessionKey{root, session}, repo, checkout, id, key}
      C.TaskIO.pure(M.Snapshot, M.Snapshot{saved, actual, name, state})
    case _:
      stale(M.Snapshot)

# Keep the original reservation and credentials across lock acquisition.
# Read the saved slot separately from the registry and the live lease.
def snapshot(+db: U32, +name: String, +id: String, +key: P.Credentials, state: P.State) -> C.TaskIO(M.Snapshot):
  do C.TaskIO<M.Snapshot>:
    verify(db, name, id, key)
    row : List<String> <- D.row(db, "SELECT b.root,b.session,b.repository,b.checkout,c.repository "
      ++ "FROM sessions b JOIN checkouts c ON c.name=? WHERE b.reservation_id=?", [name, id], 5n)
    assemble(row, name, id, key, state)

def searching(decision: M.Booking) -> Bool:
  match decision:
    case M.Search{}:
      True{}
    case _:
      False{}

def allow_search(binding: Binding, caller_key: M.SessionKey, repo: String, task: String) -> Bool:
  match binding:
    case Missing{}:
      searching(M.book(caller_key, None{}, repo, task))
    case _:
      False{}

# Check before candidate selection and again in the initial lease transaction.
def require_search(+db: U32, +session: String, repo: String, task: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    current : Binding <- lookup(db, session)
    held : String <- D.scalar(db, "SELECT checkout FROM leases WHERE owner=? LIMIT 1", [session])
    C.require(String.is_empty(held), 3, "session_changed", "Existing reservation without a binding. Inspect status.")
    identity : M.SessionKey <- caller(db, session)
    C.require(allow_search(current, identity, repo, task), 3, "session_changed", "Session changed. Inspect status.")

def persist_result(+db: U32, name: String, id: String, +key: P.Credentials, saved: Maybe<M.Binding>) -> C.TaskIO(Unit):
  match saved:
    case Some{_}:
      C.TaskIO.pure(Unit, Unit{})
    case None{}:
      do C.TaskIO<Unit>:
        D.execute(db, "DELETE FROM sessions WHERE checkout=? AND reservation_id=? AND owner=? AND token=?", [name, id, P.owner(key), P.token(key)])
        L.one_change(db)

# Called before writing the final event and lease, in the same transaction.
def complete(+db: U32, +name: String, id: String, +key: P.Credentials, state: P.State,
             op: P.Operation, outcome: P.ResultOfSync) -> C.TaskIO(Unit):
  match id:
    case "":
      C.TaskIO.pure(Unit, Unit{})
    case +saved:
      do C.TaskIO<Unit>:
        +identity : M.SessionKey <- caller(db, P.owner(key))
        +s : M.Snapshot <- snapshot(db, name, saved, key, state)
        C.require(M.verified(identity, s), 3, "session_changed", "Reservation changed during synchronization.")
        persist_result(db, name, saved, key, M.after(identity, s, op, outcome))
