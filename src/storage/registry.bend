import Base
import ./schema.bend as Schema
import ../domain/readiness.bend as G
import ./db.bend as D
import ../application/common.bend as C
import ../git/local.bend as Git
import ../terminal/zone.bend as Zone

def install(+db: U32, +root: String, name: String, zone: String, v: String) -> C.TaskIO(Unit):
  match v:
    case "0":
      do C.TaskIO<Unit>:
        empty : String <- D.scalar(db, "SELECT 'yes' WHERE NOT EXISTS(SELECT 1 FROM sqlite_master)", [])
        C.usage(String.eq(empty, "yes"), "Refusing to initialize a nonempty database.")
        Schema.create_v1(db)
        Schema.upgrade(db, "1")
        id : String <- D.random_id()
        D.execute(db, "INSERT INTO settings VALUES(1,?,?,?,?)", [id, root, C.nonempty(name, Git.basename(root)), C.nonempty(zone, "UTC")])
    case existing:
      do C.TaskIO<Unit>:
        Schema.upgrade(db, existing)
        found : String <- D.scalar(db, "SELECT 'yes' FROM settings WHERE root=?1 AND (?2='' OR name=?2) AND (?3='' OR time_zone=?3)", [root, name, zone])
        C.usage(String.eq(found, "yes"), "Pool already initialized with different settings.")

def write_ignore(pair: File & Result<&1, &1, U32 & String, Unit>) -> C.TaskIO(Unit):
  (file, r) = pair
  do C.TaskIO<Unit>:
    C.lift(Unit, File.close(file))
    C.checked(Unit, r, "Cannot write pool .gitignore.")

def ignore_file(path: String, exists: Bool) -> C.TaskIO(Unit):
  match exists:
    case True{}:
      C.TaskIO.pure(Unit, Unit{})
    case False{}:
      do C.TaskIO<Unit>:
        opened : Result<&1, &1, U32 & String, File> <- C.lift(Result<&1, &1, U32 & String, File>, File.open(path, "x"))
        file : File <- C.checked(File, opened, "Cannot create pool .gitignore.")
        r : File & Result<&1, &1, U32 & String, Unit> <- C.lift(File & Result<&1, &1, U32 & String, Unit>, File.write(file, "*\n"))
        write_ignore(r)

def connect(+path: String) -> C.TaskIO(U32):
  do C.TaskIO<U32>:
    link : Bool <- Git.test("-L", path)
    C.usage(Bool.not(link), "Expected a regular database file.")
    +db : U32 <- D.open(path)
    C.on_error(U32, (do C.TaskIO<U32>:
      D.exec(db, "PRAGMA busy_timeout=5000")
      D.exec(db, "PRAGMA foreign_keys=ON")
      return db
    ), D.close(db))

def private_directory(+dir: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    owner : Bool <- Git.test("-O", dir)
    mode : Git.Output <- Git.run("stat", ["-c", "%a", "--", dir])
    C.usage(owner && String.eq(Git.line(mode), "700"), "Pool directory must belong to this user and have mode 700.")

def init(+path: String, name: String, +zone: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    Zone.validate(C.nonempty(zone, "UTC"))
    created : Git.Output <- Git.run("mkdir", ["-p", "--", path])
    C.usage(Git.ok(created), "Cannot create pool directory.")
    +root : String <- Git.canonical(path)
    +dir : String = root ++ "/.repo-pool-bend"
    made : Git.Output <- Git.run("mkdir", ["-p", "-m", "700", "--", dir])
    C.usage(Git.ok(made), "Cannot create database directory.")
    private_directory(dir)
    +ignore : String = dir ++ "/.gitignore"
    exists : Bool <- Git.test("-e", ignore)
    ignore_file(ignore, exists)
    +file : String = dir ++ "/pool.db"
    +db : U32 <- connect(file)
    C.finally(String, (do C.TaskIO<String>:
      D.exec(db, "BEGIN IMMEDIATE")
      v : String <- Schema.version(db)
      install(db, root, name, zone, v)
      D.exec(db, "COMMIT")
      wal : String <- D.scalar(db, "PRAGMA journal_mode=WAL", [])
      C.require(String.eq(wal, "wal"), 1, "wal_failed", "SQLite WAL is unavailable.")
      out : String <- D.scalar(db, "SELECT json_object('name',name,'root',root,'database',?,'time_zone',time_zone) FROM settings", [file])
      return out
    ), D.close(db))

def open(path: String) -> C.TaskIO(U32):
  do C.TaskIO<U32>:
    +root : String <- Git.canonical(path)
    +dir : String = root ++ "/.repo-pool-bend"
    +file : String = dir ++ "/pool.db"
    exists : Bool <- Git.test("-f", file)
    C.require(exists, 2, "pool_not_found", "No Git Inn pool here. Use --pool PATH or run git inn pool create SOURCE.")
    private_directory(dir)
    +db : U32 <- connect(file)
    C.on_error(U32, (do C.TaskIO<U32>:
      v : String <- Schema.version(db)
      C.require(C.contains(["1", "2", "3", "4", "5"], v), 2, "schema_version", "Unsupported database version.")
      registered : String <- D.scalar(db, "SELECT root FROM settings", [])
      C.usage(String.eq(root, registered), "Pool root has changed.")
      return db
    ), D.close(db))

# Merge only omitted options with saved settings. The write-side check below
# repeats the comparison under the registry lock after Git validation.
type Group is Data:
  Group{base: String, remote: String, mode: String, identity: String}

def new_group(base: String, remote: String, mode: String) -> Group:
  Group{C.nonempty(base, "main"), C.nonempty(remote, "origin"), C.nonempty(mode, "on-claim"), ""}

def unpack_group(fields: List<String>, defaults: Group) -> C.TaskIO(Group):
  match fields:
    case Nil{}:
      C.TaskIO.pure(Group, defaults)
    case base <> remote <> mode <> identity <> "yes" <> Nil{}:
      C.TaskIO.pure(Group, Group{base, remote, mode, identity})
    case _:
      C.fail(Group, 2, "repo_exists", "Different repository settings. Check git inn pool and omit conflicting options.")

def group(+db: U32, repo: String, +base: String, +remote: String, +mode: String) -> C.TaskIO(Group):
  do C.TaskIO<Group>:
    v : String <- Schema.version(db)
    saved : String = Bool.pick(String, String.eq(v, "1"),
      "(SELECT name,base_branch,'origin' AS remote,'none' AS sync_mode,'' AS remote_identity FROM repositories)", "repositories")
    fields : List<String> <- D.row(db, "SELECT base_branch,remote,sync_mode,remote_identity,"
      ++ "CASE WHEN (?2='' OR base_branch=?2) AND (?3='' OR remote=?3) "
      ++ "AND (?4='' OR sync_mode=?4 OR (sync_mode='ff-only' AND ?4='both')) THEN 'yes' ELSE 'no' END "
      ++ "FROM " ++ saved ++ " WHERE name=?1", [repo, base, remote, mode], 5n)
    unpack_group(fields, new_group(base, remote, mode))

def ensure_group(+db: U32, +repo: String, settings: Group) -> C.TaskIO(Unit):
  Group{+base, +remote, +mode, _} = settings
  do C.TaskIO<Unit>:
    D.execute(db, "INSERT INTO repositories(name,base_branch,remote,sync_mode) VALUES(?,?,?,?) ON CONFLICT(name) DO NOTHING",
      [repo, base, remote, mode])
    found : String <- D.scalar(db, "SELECT 'yes' FROM repositories WHERE name=?1 AND base_branch=?2 AND remote=?3 "
      ++ "AND (sync_mode=?4 OR (sync_mode IN ('both','ff-only') AND ?4 IN ('both','ff-only')))", [repo, base, remote, mode])
    C.require(String.eq(found, "yes"), 2, "repo_exists", "Different repository settings. Check git inn pool and omit conflicting options.")

def repo_exists(db: U32, name: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    found : String <- D.scalar(db, "SELECT 'yes' WHERE ?1='' OR EXISTS(SELECT 1 FROM repositories WHERE name=?1)", [name])
    C.require(String.eq(found, "yes"), 2, "repo_not_found", "Unknown repository.")

def marker(path: String) -> String:
  path ++ "/.git/repo-pool-bend.db"

def pool_id(db: U32) -> C.TaskIO(String):
  D.scalar(db, "SELECT id FROM settings", [])

# An interrupted registration can leave an empty SQLite file. Do not prepare
# a query against binding until its schema exists. Never replace the file.
def identify(binding: String) -> G.Check:
  match binding:
    case "ours":
      G.Eligible{}
    case "empty":
      G.Ineligible{G.BindingIncomplete{}}
    case _:
      G.Ineligible{G.BindingChanged{}}

def binding(+gate: U32, id: String, name: String) -> C.TaskIO(G.Check):
  do C.TaskIO<G.Check>:
    shape : String <- D.scalar(gate, "SELECT CAST(count(*) AS TEXT) FROM pragma_table_info('binding') WHERE name IN ('singleton','pool_id','checkout')", [])
    found : String <- Bool.pick(C.TaskIO(String), String.eq(shape, "3"),
      D.scalar(gate, "SELECT CASE WHEN count(*)=0 THEN 'empty' "
        ++ "WHEN count(*)=1 AND singleton=1 AND pool_id=? AND checkout=? THEN 'ours' ELSE 'foreign' END FROM binding", [id, name]),
      C.TaskIO.pure(String, "empty"))
    return identify(found)

def incomplete(check: G.Check) -> Bool:
  match check:
    case G.Ineligible{G.BindingIncomplete{}}:
      True{}
    case _:
      False{}

# A new pool cannot own any existing binding. Only inspect regular files,
# leaving absent and interrupted markers for bind_checkout under the gate.
def require_unbound(path: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    +file : String = marker(path)
    link : Bool <- Git.test("-L", file)
    C.usage(Bool.not(link), "Expected a regular database file.")
    exists : Bool <- Git.test("-e", file)
    Bool.pick(C.TaskIO(Unit), exists, (do C.TaskIO<Unit>:
      regular : Bool <- Git.test("-f", file)
      C.usage(regular, "Expected a regular database file.")
      +gate : U32 <- connect(file)
      check : G.Check <- C.finally(G.Check, binding(gate, "", ""), D.close(gate))
      C.require(incomplete(check), 3, "checkout_registered", "Checkout belongs to another pool.")
    ), C.TaskIO.pure(Unit, Unit{}))

def belongs(gate: U32, id: String, name: String) -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    issue : G.Check <- binding(gate, id, name)
    return G.ok(issue)

def bind_checkout(+db: U32, +gate: U32, +name: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    +id : String <- pool_id(db)
    D.exec(gate, "CREATE TABLE IF NOT EXISTS binding(singleton INTEGER PRIMARY KEY CHECK(singleton=1),pool_id TEXT NOT NULL,checkout TEXT NOT NULL)")
    D.execute(gate, "INSERT INTO binding VALUES(1,?,?) ON CONFLICT(singleton) DO NOTHING", [id, name])
    bound : Bool <- belongs(gate, id, name)
    C.require(bound, 3, "checkout_registered", "Checkout belongs to another pool.")
    # Keep the original lock file and binding intact when upgrading a marker.
    root : String <- D.scalar(db, "SELECT root FROM settings", [])
    D.exec(gate, "CREATE TABLE IF NOT EXISTS location(singleton INTEGER PRIMARY KEY CHECK(singleton=1),root TEXT NOT NULL)")
    D.execute(gate, "INSERT INTO location VALUES(1,?) ON CONFLICT(singleton) DO UPDATE SET root=excluded.root", [root])

def register(+db: U32, +repo: String, +path: String, +name: String, settings: Group, +identity: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +gate : U32 <- connect(marker(path))
    C.finally(String, (do C.TaskIO<String>:
      D.exec(gate, "BEGIN IMMEDIATE")
      D.exec(db, "BEGIN IMMEDIATE")
      v : String <- Schema.version(db)
      Schema.upgrade(db, v)
      ensure_group(db, repo, settings)
      D.execute(db, "UPDATE repositories SET remote_identity=? WHERE name=? AND remote_identity=''", [identity, repo])
      expected : String <- D.scalar(db, "SELECT remote_identity FROM repositories WHERE name=?", [repo])
      C.require(String.eq(identity, expected), 2, "remote_mismatch", "Checkout has a different fetch remote.")
      D.execute(db, "INSERT INTO checkouts VALUES(?,?,?) ON CONFLICT DO NOTHING", [name, repo, path])
      +out : String <- D.scalar(db, "SELECT json_object('name',name,'repository',repository,'path',path) FROM checkouts WHERE name=? AND repository=? AND path=?", [name, repo, path])
      C.require(Bool.not(String.is_empty(out)), 2, "checkout_exists", "Checkout name or path already registered.")
      bind_checkout(db, gate, name)
      # Keep the binding if interrupted here. Registration is idempotent.
      D.exec(gate, "COMMIT")
      D.exec(db, "COMMIT")
      return out
    ), D.close(gate))

type Checkout is Data:
  Checkout{name: String, path: String, config: G.Config}

def unpack(name: String, fields: List<String>) -> C.TaskIO(Checkout):
  match fields:
    case path <> base <> remote <> identity <> Nil{}:
      C.TaskIO.pure(Checkout, Checkout{name, path, G.Config{base, remote, identity}})
    case _:
      C.fail(Checkout, 2, "checkout_not_found", "Unknown checkout in the selected repository.")

def checkout(db: U32, +name: String, repo: String) -> C.TaskIO(Checkout):
  do C.TaskIO<Checkout>:
    fields : List<String> <- D.row(db, "SELECT c.path,r.base_branch,CASE WHEN r.sync_mode='none' THEN '' ELSE r.remote END,r.remote_identity "
      ++ "FROM checkouts c JOIN repositories r ON r.name=c.repository WHERE c.name=?1 AND (?2='' OR c.repository=?2)", [name, repo], 4n)
    unpack(name, fields)

def names(text: String) -> +List<String>:
  match text:
    case "":
      []
    case value:
      String.split(value, '\n')

def candidates(+db: U32, +repo: String, +prefer: String) -> C.TaskIO(+List<String>):
  do C.TaskIO<+List<String>>:
    repo_exists(db, repo)
    allowed : String <- D.scalar(db, "SELECT 'yes' WHERE ?1='' OR EXISTS(SELECT 1 FROM checkouts WHERE name=?1 AND repository=?2)", [prefer, repo])
    C.require(String.eq(allowed, "yes"), 2, "invalid_preference", "Preferred checkout not in this repository.")
    # Names are restricted to ASCII letters, digits, dot, dash and underscore.
    joined : String <- D.scalar(db, "SELECT coalesce(group_concat(name,char(10)),'') FROM "
      ++ "(SELECT name FROM checkouts WHERE ?1='' OR repository=?1 ORDER BY name=?2 DESC,name)", [repo, prefer])
    return names(joined)

def selection_error(db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    message : String <- D.scalar(db, "SELECT json_object('error',json_object('code','repo_required','message',"
      ++ "CASE WHEN count(*)=0 THEN 'Empty pool. Use pool create SOURCE or pool register PATH --repo NAME.' "
      ++ "ELSE 'Choose --repo NAME from: '||group_concat(name,', ') END)) FROM (SELECT name FROM repositories ORDER BY name)", [])
    C.abort(Unit, 2, message)

def auto_repo(+db: U32, specified: String) -> C.TaskIO(String):
  match specified:
    case "":
      do C.TaskIO<String>:
        +repo : String <- D.scalar(db, "SELECT min(name) FROM repositories HAVING count(*)=1", [])
        Bool.pick(C.TaskIO(Unit), String.is_empty(repo), selection_error(db), C.TaskIO.pure(Unit, Unit{}))
        return repo
    case repo:
      C.TaskIO.pure(String, repo)

def accessible_read(+reader: Git.Reader) -> C.TaskIO(Bool):
  Git.Reader{+path, _} = reader
  do C.TaskIO<Bool>:
    healthy : Bool <- Git.independent_read(reader)
    exists : Bool <- Git.test("-f", marker(path))
    link : Bool <- Git.test("-L", marker(path))
    return healthy && exists && Bool.not(link)

def accessible(path: String) -> C.TaskIO(Bool):
  accessible_read(Git.Reader{path, False{}})

# Probe only the marker. Never convert a pool database error or any failure
# after saving a reservation into a skippable candidate.
type Gate is Data:
  Opened{db: U32}
  Refused{reason: G.Reason}

def checked_gate(+gate: U32, check: G.Check) -> C.TaskIO(Gate):
  match check:
    case G.Eligible{}:
      C.TaskIO.pure(Gate, Opened{gate})
    case G.Ineligible{reason}:
      do C.TaskIO<Gate>:
        D.close(gate)
        return Refused{reason}

def probe(path: String, id: String, name: String, write: Bool) -> C.TaskIO(Gate):
  do C.TaskIO<Gate>:
    +gate : U32 <- D.open(marker(path))
    check : G.Check <- C.on_error(G.Check, (do C.TaskIO<G.Check>:
      acquired : Bool <- Bool.pick(C.TaskIO(Bool), write, D.try_lock(gate), C.TaskIO.pure(Bool, True{}))
      Bool.pick(C.TaskIO(G.Check), acquired, binding(gate, id, name), C.TaskIO.pure(G.Check, G.Ineligible{G.Busy{}}))
    ), D.close(gate))
    checked_gate(gate, check)

def availability(result: Result<&1, &1, C.Problem, Gate>) -> Gate:
  match result:
    case Done{gate}:
      gate
    case Fail{C.Diagnostic{3, _}}:
      Refused{G.Busy{}}
    case Fail{_}:
      Refused{G.Unavailable{}}

def check_gate(+reader: Git.Reader, id: String, name: String, write: Bool) -> C.TaskIO(Gate):
  Git.Reader{path, _} = reader
  do C.TaskIO<Gate>:
    safe : Bool <- accessible_read(reader)
    result : Result<&1, &1, C.Problem, Gate> <- C.lift(Result<&1, &1, C.Problem, Gate>,
      Bool.pick(C.TaskIO(Gate), safe, probe(path, id, name, write), C.TaskIO.pure(Gate, Refused{G.Unavailable{}})))
    return availability(result)

def gate(path: String, id: String, name: String, write: Bool) -> C.TaskIO(Gate):
  check_gate(Git.Reader{path, False{}}, id, name, write)
