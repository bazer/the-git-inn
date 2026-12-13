import Base
import ../application/common.bend as C
import ../domain/pool.bend as P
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
