import Base
import ../storage/schema.bend as Schema
import ./common.bend as C
import ../storage/db.bend as D
import ../git/local.bend as Git
import ../storage/registry.bend as R

# Walk the physical path. Test each directory once, including /.
def nearest(parts: +List<String>, +path: String) -> C.TaskIO(String):
  match parts:
    case Nil{}:
      C.TaskIO.pure(String, "")
    case part <> rest:
      do C.TaskIO<String>:
        here : Bool <- Git.test("-f", path ++ "/.repo-pool-bend/pool.db")
        length : Nat = Nat.sub(String.length(path), Nat.add(String.length(part), 1n))
        parent : String = String.take(path, Nat.max(length, 1n))
        Bool.pick(C.TaskIO(String), here, C.TaskIO.pure(String, path), nearest(rest, parent))

# The checkout marker is a hint. Before any migration or operation require
# the pool to confirm its identity and the exact registered name and path.
def verify(path: String, fields: List<String>, open_pool: String -> C.TaskIO(U32)) -> C.TaskIO(U32):
  match fields:
    case +root <> id <> name <> Nil{}:
      do C.TaskIO<U32>:
        C.require(String.starts_with(root, "/"), 2, "binding_invalid", "Invalid pool root in checkout marker.")
        +db : U32 <- open_pool(root)
        C.on_error(U32, (do C.TaskIO<U32>:
          match_found : String <- D.scalar(db, "SELECT 'yes' FROM settings s,checkouts c "
            ++ "WHERE s.root=? AND s.id=? AND c.name=? AND c.path=?", [root, id, name, path])
          C.require(String.eq(match_found, "yes"), 2, "binding_invalid", "Checkout marker does not match the pool.")
          return db
        ), D.close(db))
    case _:
      C.fail(U32, 2, "binding_invalid", "Incomplete checkout marker.")

def from_checkout(open_pool: String -> C.TaskIO(U32)) -> C.TaskIO(U32):
  do C.TaskIO<U32>:
    repo : Git.Output <- Git.git(".", ["rev-parse", "--show-toplevel"])
    +path : String = Git.line(repo)
    C.require(Bool.not(String.is_empty(path)), 2, "pool_not_found", "No Git Inn pool here. Use --pool or init.")
    +file : String = R.marker(path)
    exists : Bool <- Git.test("-f", file)
    C.require(exists, 2, "pool_not_found", "No Git Inn pool here. Use --pool or init.")
    safe : Bool <- R.accessible(path)
    C.require(safe, 2, "binding_invalid", "Invalid checkout or marker.")
    +gate : U32 <- R.connect(file)
    fields : List<String> <- C.finally(List<String>, (do C.TaskIO<List<String>>:
      located : String <- D.scalar(gate, "SELECT name FROM sqlite_master WHERE type='table' AND name='location'", [])
      C.require(String.eq(located, "location"), 2, "pool_location_missing", "Use --pool and repeat checkout add to update the marker.")
      result : List<String> <- D.row(gate, "SELECT root,pool_id,checkout FROM location JOIN binding USING(singleton) WHERE singleton=1", [], 3n)
      return result
    ), D.close(gate))
    verify(path, fields, open_pool)

def select(root: String, open_pool: String -> C.TaskIO(U32)) -> C.TaskIO(U32):
  match root:
    case "":
      from_checkout(open_pool)
    case path:
      open_pool(path)

def locate(path: String, open_pool: String -> C.TaskIO(U32)) -> C.TaskIO(U32):
  match path:
    case "":
      do C.TaskIO<U32>:
        +cwd : String <- Git.canonical(".")
        +root : String <- nearest(List.reverse(&2, String, String.split(cwd, '/')), cwd)
        select(root, open_pool)
    case configured:
      open_pool(configured)

def open(path: String, preview: Bool) -> C.TaskIO(U32):
  do C.TaskIO<U32>:
    +db : U32 <- locate(path, R.open)
    C.on_error(U32, (do C.TaskIO<U32>:
      upgrading : Bool <- Schema.stage(db)
      Bool.pick(C.TaskIO(Unit), upgrading && Bool.not(preview), D.exec(db, "COMMIT"), C.TaskIO.pure(Unit, Unit{}))
      return db
    ), D.close(db))
