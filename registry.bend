import Base
import ./db.bend as D
import ./common.bend as C
import ./local.bend as Git
import ./remote.bend as Remote
import ./zone.bend as Zone

def schema(+db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    D.exec(db, "CREATE TABLE settings(singleton INTEGER PRIMARY KEY CHECK(singleton=1), id TEXT UNIQUE NOT NULL, root TEXT NOT NULL, name TEXT NOT NULL)")
    D.exec(db, "CREATE TABLE repositories(name TEXT PRIMARY KEY NOT NULL, base_branch TEXT NOT NULL)")
    D.exec(db, "CREATE TABLE checkouts(name TEXT PRIMARY KEY NOT NULL, repository TEXT NOT NULL REFERENCES repositories(name), path TEXT UNIQUE NOT NULL)")
    D.exec(db, "CREATE TABLE leases(checkout TEXT PRIMARY KEY NOT NULL REFERENCES checkouts(name), "
      ++ "reservation_id TEXT NOT NULL UNIQUE, owner TEXT NOT NULL CHECK(length(owner)>0), token TEXT NOT NULL UNIQUE, "
      ++ "task TEXT NOT NULL CHECK(length(task)>0), claimed_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, "
      ++ "state TEXT NOT NULL, operation TEXT NOT NULL, CHECK((state='claiming' AND operation='claim') OR "
      ++ "(state='claimed' AND operation='') OR (state='releasing' AND operation='release') OR "
      ++ "(state='blocked' AND operation IN ('claim','release'))))")
    D.exec(db, "CREATE TABLE events(sequence INTEGER PRIMARY KEY AUTOINCREMENT, at INTEGER NOT NULL, kind TEXT NOT NULL, "
      ++ "checkout TEXT NOT NULL REFERENCES checkouts(name), reservation_id TEXT NOT NULL, owner TEXT NOT NULL, task TEXT NOT NULL, operation TEXT NOT NULL)")
    D.exec(db, "CREATE INDEX events_checkout ON events(checkout,sequence DESC)")

def add_time_zone(+db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    D.exec(db, "ALTER TABLE settings ADD COLUMN time_zone TEXT NOT NULL DEFAULT 'UTC'")
    D.exec(db, "PRAGMA user_version=4")

def import_tables(+db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    D.exec(db, "CREATE TABLE imports(sha256 TEXT PRIMARY KEY NOT NULL, repository TEXT NOT NULL REFERENCES repositories(name), "
      ++ "root TEXT NOT NULL, imported_at INTEGER NOT NULL, checkouts INTEGER NOT NULL, leases INTEGER NOT NULL, events INTEGER NOT NULL, metadata TEXT NOT NULL)")
    D.exec(db, "ALTER TABLE events ADD COLUMN source_id TEXT")
    D.exec(db, "ALTER TABLE events ADD COLUMN source_json TEXT")
    add_time_zone(db)

# Version 1 had no network operations. Existing repositories must keep that
# behavior, including when a lease is recovered across the upgrade.
def upgrade(+db: U32, v: String) -> C.TaskIO(Unit):
  match v:
    case "1":
      do C.TaskIO<Unit>:
        D.exec(db, "ALTER TABLE repositories ADD COLUMN remote TEXT NOT NULL DEFAULT 'origin'")
        D.exec(db, "ALTER TABLE repositories ADD COLUMN sync_mode TEXT NOT NULL DEFAULT 'none' CHECK(sync_mode IN ('none','ff-only'))")
        D.exec(db, "ALTER TABLE repositories ADD COLUMN remote_identity TEXT NOT NULL DEFAULT ''")
        D.exec(db, "ALTER TABLE leases ADD COLUMN error TEXT NOT NULL DEFAULT ''")
        D.exec(db, "ALTER TABLE leases ADD COLUMN pulled_at INTEGER")
        D.exec(db, "ALTER TABLE events ADD COLUMN error TEXT NOT NULL DEFAULT ''")
        D.exec(db, "ALTER TABLE events ADD COLUMN head TEXT NOT NULL DEFAULT ''")
        import_tables(db)
    case "2":
      import_tables(db)
    case "3":
      add_time_zone(db)
    case "4":
      C.TaskIO.pure(Unit, Unit{})
    case _:
      C.fail(Unit, 2, "schema_version", "Unsupported database version.")

def version(db: U32) -> C.TaskIO(String):
  D.scalar(db, "SELECT CAST(user_version AS TEXT) FROM pragma_user_version", [])

def migrate(+db: U32, v: String, preview: Bool) -> C.TaskIO(Unit):
  match v preview:
    case "4" _:
      C.TaskIO.pure(Unit, Unit{})
    case previous True{}:
      # Closing the dry-run connection rolls back even the schema changes.
      do C.TaskIO<Unit>:
        D.exec(db, "BEGIN")
        upgrade(db, previous)
    case _ False{}:
      do C.TaskIO<Unit>:
        D.exec(db, "BEGIN IMMEDIATE")
        current : String <- version(db)
        upgrade(db, current)
        D.exec(db, "COMMIT")

def install(+db: U32, +root: String, name: String, zone: String, v: String) -> C.TaskIO(Unit):
  match v:
    case "0":
      do C.TaskIO<Unit>:
        empty : String <- D.scalar(db, "SELECT 'yes' WHERE NOT EXISTS(SELECT 1 FROM sqlite_master)", [])
        C.usage(String.eq(empty, "yes"), "Refusing to initialize a nonempty database.")
        schema(db)
        upgrade(db, "1")
        id : String <- D.random_id()
        D.execute(db, "INSERT INTO settings VALUES(1,?,?,?,?)", [id, root, C.nonempty(name, Git.basename(root)), C.nonempty(zone, "UTC")])
    case existing:
      do C.TaskIO<Unit>:
        upgrade(db, existing)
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
    D.exec(db, "PRAGMA busy_timeout=5000")
    D.exec(db, "PRAGMA foreign_keys=ON")
    return db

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
    D.exec(db, "BEGIN IMMEDIATE")
    v : String <- version(db)
    install(db, root, name, zone, v)
    D.exec(db, "COMMIT")
    wal : String <- D.scalar(db, "PRAGMA journal_mode=WAL", [])
    C.require(String.eq(wal, "wal"), 1, "wal_failed", "SQLite WAL is unavailable.")
    out : String <- D.scalar(db, "SELECT json_object('name',name,'root',root,'database',?,'time_zone',time_zone) FROM settings", [file])
    D.close(db)
    return out

def open(path: String) -> C.TaskIO(U32):
  do C.TaskIO<U32>:
    +root : String <- Git.canonical(path)
    +dir : String = root ++ "/.repo-pool-bend"
    +file : String = dir ++ "/pool.db"
    exists : Bool <- Git.test("-f", file)
    C.require(exists, 2, "pool_not_found", "No Git Inn pool here. Use --pool or init.")
    private_directory(dir)
    +db : U32 <- connect(file)
    v : String <- version(db)
    C.require(C.contains(["1", "2", "3", "4"], v), 2, "schema_version", "Unsupported database version.")
    registered : String <- D.scalar(db, "SELECT root FROM settings", [])
    C.usage(String.eq(root, registered), "Pool root has changed.")
    return db

def repo_json() -> String:
  "json_object('name',name,'base_branch',base_branch,'remote',remote,'sync_mode',sync_mode)"

def repo_add(+db: U32, +repo: String, +base: String, +remote: String, +mode: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    C.name(repo)
    C.name(remote)
    C.usage(C.contains(["", "none", "ff-only"], mode), "Use --sync ff-only or --sync none.")
    Git.validate_branch(base)
    Git.validate_branch(remote)
    D.exec(db, "BEGIN IMMEDIATE")
    D.execute(db, "INSERT INTO repositories(name,base_branch,remote,sync_mode) VALUES(?,?,?,?) ON CONFLICT(name) DO NOTHING",
      [repo, base, remote, C.nonempty(mode, "ff-only")])
    +out : String <- D.scalar(db, "SELECT " ++ repo_json() ++ " FROM repositories WHERE name=?1 AND base_branch=?2 AND remote=?3 AND (?4='' OR sync_mode=?4)", [repo, base, remote, mode])
    C.require(Bool.not(String.is_empty(out)), 2, "repo_exists", "Repository has different settings.")
    D.exec(db, "COMMIT")
    return out

def repo_list(db: U32) -> C.TaskIO(String):
  D.scalar(db, "SELECT json_group_array(" ++ repo_json() ++ ") FROM (SELECT * FROM repositories ORDER BY name)", [])

def checkout_list(db: U32) -> C.TaskIO(String):
  D.scalar(db, "SELECT json_group_array(json_object('name',name,'repository',repository,'path',path)) FROM (SELECT * FROM checkouts ORDER BY name)", [])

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
def binding(+gate: U32, id: String, name: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    shape : String <- D.scalar(gate, "SELECT CAST(count(*) AS TEXT) FROM pragma_table_info('binding') WHERE name IN ('singleton','pool_id','checkout')", [])
    Bool.pick(C.TaskIO(String), String.eq(shape, "3"),
      D.scalar(gate, "SELECT CASE WHEN count(*)=0 THEN 'binding_incomplete' "
        ++ "WHEN count(*)=1 AND singleton=1 AND pool_id=? AND checkout=? THEN '' ELSE 'binding_changed' END FROM binding", [id, name]),
      C.TaskIO.pure(String, "binding_incomplete"))

def belongs(gate: U32, id: String, name: String) -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    issue : String <- binding(gate, id, name)
    return String.is_empty(issue)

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

def checkout_add(+db: U32, +repo: String, raw: String, requested: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    C.name(repo)
    repo_exists(db, repo)
    +path : String <- Git.canonical(raw)
    +name : String = C.nonempty(requested, Git.basename(path))
    C.name(name)
    usable : Bool <- Git.independent(path)
    C.usage(usable, "Expected an independent Git checkout root outside other pools.")
    +remote : String <- D.scalar(db, "SELECT remote FROM repositories WHERE name=? AND sync_mode='ff-only'", [repo])
    +identity : String <- Remote.identity(path, remote)
    C.require(String.is_empty(remote) || Bool.not(String.is_empty(identity)), 2, "remote_missing", "Cannot identify the configured fetch remote.")
    +gate : U32 <- connect(marker(path))
    D.exec(gate, "BEGIN IMMEDIATE")
    D.exec(db, "BEGIN IMMEDIATE")
    D.execute(db, "UPDATE repositories SET remote_identity=? WHERE name=? AND remote_identity=''", [identity, repo])
    expected : String <- D.scalar(db, "SELECT remote_identity FROM repositories WHERE name=?", [repo])
    C.require(String.eq(identity, expected), 2, "remote_mismatch", "Checkout has a different fetch remote.")
    D.execute(db, "INSERT INTO checkouts VALUES(?,?,?) ON CONFLICT DO NOTHING", [name, repo, path])
    +out : String <- D.scalar(db, "SELECT json_object('name',name,'repository',repository,'path',path) FROM checkouts WHERE name=? AND repository=? AND path=?", [name, repo, path])
    C.require(Bool.not(String.is_empty(out)), 2, "checkout_exists", "Checkout name or path already registered.")
    bind_checkout(db, gate, name)
    # Keep the binding if interrupted here. Registration is idempotent.
    D.exec(gate, "COMMIT")
    D.close(gate)
    D.exec(db, "COMMIT")
    return out

type Checkout is Data:
  Checkout{name: String, path: String, config: Remote.Config}

def unpack(name: String, fields: List<String>) -> C.TaskIO(Checkout):
  match fields:
    case path <> base <> remote <> identity <> Nil{}:
      C.TaskIO.pure(Checkout, Checkout{name, path, Remote.Config{base, remote, identity}})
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

def auto_repo(db: U32, specified: String) -> C.TaskIO(String):
  match specified:
    case "":
      do C.TaskIO<String>:
        +repo : String <- D.scalar(db, "SELECT min(name) FROM repositories HAVING count(*)=1", [])
        C.require(Bool.not(String.is_empty(repo)), 2, "repo_required", "Select --repo unless the pool has exactly one repository.")
        return repo
    case repo:
      C.TaskIO.pure(String, repo)

def accessible(+path: String) -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    healthy : Bool <- Git.independent(path)
    exists : Bool <- Git.test("-f", marker(path))
    link : Bool <- Git.test("-L", marker(path))
    return healthy && exists && Bool.not(link)
