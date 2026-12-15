import Base
import 0x8d5f1a30a3a3ca63c64b43b43f3bed41/os.bend as TtyOs
import ./discovery.bend as Discovery
import ./digest.bend as Digest
import ../cli/args.bend as A
import ./common.bend as C
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../storage/schema.bend as Schema
import ../git/local.bend as Git
import ../git/remote.bend as Remote

# Validate the actual bytes that are hashed and imported, without rereading
# the source. The temporary tables are private to this process.
def check(db: U32, condition: String, message: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    ok : String <- D.scalar(db, "SELECT 'ok' WHERE " ++ condition, [])
    C.require(String.eq(ok, "ok"), 2, "invalid_import", message)

def missing(+key: String) -> String:
  "(json_type(j,'$." ++ key ++ "') IS NOT 'text' OR trim(j->>'$." ++ key ++ "',char(9,10,11,12,13,32))='')"

def millis(+key: String) -> String:
  +x = "(j->>'$." ++ key ++ "')"
  "CASE WHEN json_type(j,'$." ++ key ++ "')='text' AND " ++ x ++ " GLOB '????-??-??[T ]??:??:??*' "
    ++ "AND date(substr(" ++ x ++ ",1,10),'+0 days')=substr(" ++ x ++ ",1,10) "
    ++ "THEN CAST(strftime('%s'," ++ x ++ ")*1000+substr(strftime('%f'," ++ x ++ "),4) AS INTEGER) END"

def parse(+db: U32, doc: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    D.exec(db, "CREATE TEMP TABLE source(doc TEXT NOT NULL)")
    D.execute(db, "INSERT INTO source VALUES(?)", [doc])
    check(db, "(SELECT json_valid(doc) FROM source)", "Expected JSON.")
    check(db, "(SELECT json_type(doc)='object' AND json_type(doc,'$.version')='integer' AND doc->>'$.version'=1 "
      ++ "AND json_type(doc,'$.leases')='object' AND coalesce(json_type(doc,'$.history'),'array')='array' FROM source)",
      "Expected version 1 with a leases object and optional history array.")
    check(db, "NOT EXISTS(SELECT 1 FROM source,json_tree(doc) GROUP BY parent,key HAVING count(*)>1) "
      ++ "AND NOT EXISTS(SELECT 1 FROM source,json_tree(doc) WHERE instr(key,char(0)) OR instr(atom,char(0)))",
      "Duplicate keys or embedded NUL.")
    check(db, "NOT EXISTS(SELECT 1 FROM source,json_each(doc,'$.leases') WHERE type<>'object') "
      ++ "AND NOT EXISTS(SELECT 1 FROM source,json_each(doc,'$.history') WHERE type<>'object')", "Expected records.")
    D.exec(db, "CREATE TEMP TABLE old_leases AS SELECT name,j,j->>'$.token' token,j->>'$.state' state,"
      ++ "coalesce(j->>'$.operation','') op," ++ millis("claimed_at") ++ " started," ++ millis("updated_at")
      ++ " updated," ++ millis("pulled_at") ++ " pulled FROM (SELECT key name,value j FROM source,json_each(doc,'$.leases'))")
    D.exec(db, "CREATE TEMP TABLE old_events AS SELECT pos,j,j->>'$.repo' name,j->>'$.id' id,j->>'$.reservation_id' token,"
      ++ millis("at") ++ " stamp FROM (SELECT key pos,value j FROM source,json_each(doc,'$.history'))")
    check(db, "NOT EXISTS(SELECT 1 FROM old_leases WHERE " ++ missing("owner") ++ " OR " ++ missing("token")
      # Linux allows 128 KiB per argument on 4 KiB pages, including --token= and NUL.
      ++ " OR length(CAST(token AS BLOB))>131063 OR " ++ missing("task") ++ " OR started IS NULL OR started<0 OR updated IS NULL OR updated<0 "
      ++ "OR (coalesce(j->>'$.pulled_at','')<>'' AND pulled IS NULL) OR state IS NULL OR NOT "
      ++ "((state='claiming' AND op='claim') OR (state='releasing' AND op='release') OR (state='claimed' AND op='') "
      ++ "OR (state='blocked' AND op IN ('claim','release')))) AND NOT EXISTS(SELECT 1 FROM old_leases GROUP BY token HAVING count(*)>1)",
      "Invalid lease, time, operation or duplicate token.")
    check(db, "NOT EXISTS(SELECT 1 FROM old_events WHERE " ++ missing("repo") ++ " OR " ++ missing("owner")
      ++ " OR " ++ missing("task") ++ " OR " ++ missing("reservation_id") ++ " OR " ++ missing("event")
      ++ " OR " ++ missing("id") ++ " OR stamp IS NULL OR stamp<0) AND NOT EXISTS(SELECT 1 FROM old_events GROUP BY id HAVING count(*)>1)",
      "Invalid history record or duplicate event id.")
    D.exec(db, "CREATE TEMP TABLE candidates(name TEXT PRIMARY KEY, path TEXT UNIQUE, identity TEXT, present INTEGER)")
    D.exec(db, "INSERT INTO candidates(name) SELECT name FROM old_leases UNION SELECT name FROM old_events")
    check(db, "NOT EXISTS(SELECT 1 FROM candidates WHERE name='' OR instr(name,char(10)))", "Invalid checkout name.")

def discover(+db: U32, names: +List<String>) -> C.TaskIO(Unit):
  match names:
    case Nil{}:
      C.TaskIO.pure(Unit, Unit{})
    case "" <> Nil{}:
      C.TaskIO.pure(Unit, Unit{})
    case +name <> rest:
      do C.TaskIO<Unit>:
        C.name(name)
        D.execute(db, "INSERT OR IGNORE INTO candidates(name) VALUES(?)", [name])
        discover(db, rest)

# No marker is created in preview. A failed prior registration may have
# left an empty database, which can still be bound on a real import.
def check_marker(path: String, pool: String, name: String, exists: Bool) -> C.TaskIO(Unit):
  match exists:
    case False{}:
      C.TaskIO.pure(Unit, Unit{})
    case True{}:
      do C.TaskIO<Unit>:
        +gate : U32 <- R.connect(R.marker(path))
        ours : Bool <- C.finally(Bool, (do C.TaskIO<Bool>:
          tables : String <- D.scalar(gate, "SELECT name FROM sqlite_master WHERE name='binding'", [])
          ours : Bool <- Bool.pick(C.TaskIO(Bool), String.is_empty(tables), C.TaskIO.pure(Bool, True{}), R.belongs(gate, pool, name))
          return ours
        ), D.close(gate))
        C.require(ours, 3, "checkout_registered", "Checkout belongs to another pool.")

def inspect(+db: U32, +path: String, +name: String, +remote: String, present: Bool) -> C.TaskIO(Unit):
  match present:
    case False{}:
      D.execute(db, "UPDATE candidates SET path=?,present=0 WHERE name=?", [path, name])
    case True{}:
      do C.TaskIO<Unit>:
        valid : Bool <- Git.independent(path)
        C.usage(valid, "Expected an independent checkout outside other pools.")
        linked : Bool <- Git.test("-L", R.marker(path))
        C.usage(Bool.not(linked), "Symlinks are not allowed in an import.")
        marker : Bool <- Git.test("-e", R.marker(path))
        pool : String <- R.pool_id(db)
        check_marker(path, pool, name, marker)
        +id : String <- Remote.identity(path, remote)
        C.require(String.is_empty(remote) || Bool.not(String.is_empty(id)), 2, "remote_missing", "Missing fetch remote.")
        D.execute(db, "UPDATE candidates SET path=?,present=1,identity=? WHERE name=?", [path, id, name])

def prepare(+db: U32, +root: String, +remote: String, names: +List<String>) -> C.TaskIO(Unit):
  match names:
    case Nil{}:
      C.TaskIO.pure(Unit, Unit{})
    case +name <> rest:
      do C.TaskIO<Unit>:
        C.name(name)
        +path : String = root ++ "/" ++ name
        link : Bool <- Git.test("-L", path)
        C.usage(Bool.not(link), "Symlinks are not allowed in an import.")
        exists : Bool <- Git.test("-e", path)
        inspect(db, path, name, remote, exists)
        prepare(db, root, remote, rest)

def bind_all(+db: U32, names: +List<String>) -> C.TaskIO(Unit):
  match names:
    case Nil{}:
      C.TaskIO.pure(Unit, Unit{})
    case +name <> rest:
      do C.TaskIO<Unit>:
        +path : String <- D.scalar(db, "SELECT path FROM candidates WHERE name=?", [name])
        usable : Bool <- Git.independent(path)
        C.usage(usable, "Checkout changed during import.")
        +gate : U32 <- R.connect(R.marker(path))
        C.finally(Unit, (do C.TaskIO<Unit>:
          locked : Bool <- D.try_lock(gate)
          C.require(locked, 3, "busy", "Checkout is in use.")
          R.bind_checkout(db, gate, name)
          D.exec(gate, "COMMIT")
          return Unit{}
        ), D.close(gate))
        bind_all(db, rest)

def validate(+db: U32, +repo: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    used : String <- D.scalar(db, "SELECT 'yes' FROM checkouts WHERE repository=? AND (name IN "
      ++ "(SELECT checkout FROM events) OR name IN (SELECT checkout FROM leases)) LIMIT 1", [repo])
    C.require(String.is_empty(used), 2, "import_not_empty", "Destination already has history or leases.")
    conflict : String <- D.scalar(db, "SELECT 'yes' FROM checkouts c JOIN candidates i ON c.name=i.name OR c.path=i.path "
      ++ "WHERE c.name<>i.name OR c.path<>i.path OR c.repository<>? LIMIT 1", [repo])
    C.require(String.is_empty(conflict), 2, "import_conflict", "Conflicting checkout name or path.")
    mismatch : String <- D.scalar(db, "SELECT 'yes' WHERE (SELECT count(*) FROM (SELECT identity FROM candidates WHERE identity<>'' "
      ++ "UNION SELECT remote_identity FROM target WHERE name=? AND remote_identity<>''))>1", [repo])
    C.require(String.is_empty(mismatch), 2, "remote_mismatch", "Conflicting fetch remotes.")
    check(db, "NOT EXISTS(SELECT 1 FROM leases JOIN old_leases USING(token))", "Reservation token already in use.")

# The old registry often used the secret token as its public reservation id.
# Assign one fresh public id per legacy reservation, shared by its events.
def save(+db: U32, +repo: String, root: String, hash: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    D.exec(db, "INSERT INTO repositories(name,base_branch,remote,sync_mode) "
      ++ "SELECT name,base_branch,remote,sync_mode FROM target WHERE true ON CONFLICT(name) DO NOTHING")
    D.execute(db, "UPDATE repositories SET remote_identity=coalesce((SELECT identity FROM candidates WHERE present=1 LIMIT 1),'') "
      ++ "WHERE name=? AND remote_identity=''", [repo])
    D.execute(db, "INSERT INTO checkouts SELECT name,?,path FROM candidates WHERE true ON CONFLICT(name) DO NOTHING", [repo])
    D.exec(db, "CREATE TEMP TABLE ids AS SELECT name,token,lower(hex(randomblob(16))) id FROM "
      ++ "(SELECT DISTINCT name,token FROM old_events)")
    D.exec(db, "CREATE UNIQUE INDEX temp.by_token ON ids(name,token)")
    D.exec(db, "INSERT INTO events(at,kind,checkout,reservation_id,owner,task,operation,source_id,source_json) "
      ++ "SELECT stamp,j->>'$.event',name,ids.id,j->>'$.owner',j->>'$.task',coalesce(j->>'$.operation',''),e.id,j "
      ++ "FROM old_events e JOIN ids USING(name,token) ORDER BY pos")
    now : Nat <- D.now(db)
    D.execute(db, "INSERT INTO imports SELECT ?,?,?,?,(SELECT count(*) FROM candidates),(SELECT count(*) FROM old_leases),"
      ++ "(SELECT count(*) FROM old_events),json_remove(doc,'$.leases','$.history') FROM source", [hash, repo, root, Nat.show(now)])
    present : String <- D.scalar(db, "SELECT coalesce(group_concat(name,char(10)),'') FROM (SELECT name FROM candidates WHERE present=1 ORDER BY name)", [])
    bind_all(db, R.names(present))

def previous(+db: U32, +repo: String, +root: String, +hash: String, dry: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +result : String <- D.scalar(db, "SELECT CASE WHEN repository=?1 AND root=?2 THEN json_object('sha256',sha256,'checkouts',checkouts,"
      ++ "'leases',leases,'events',events,'already_imported',json('true'),'dry_run',json(?4)) ELSE 'conflict' END FROM imports WHERE sha256=?3",
      [repo, root, hash, Bool.pick(String, dry, "true", "false")])
    C.require(Bool.not(String.eq(result, "conflict")), 2, "import_exists", "This source was imported elsewhere.")
    return result

# Project old settings without migrating the pool during preview. Version 1
# predates fetch policies and upgrades to local-only operation.
def settings(+db: U32, +a: A.Args, +repo: String, version: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    +base : String = A.get(a, "--base-branch")
    +remote : String = A.get(a, "--remote")
    +sync : String = A.get(a, "--sync")
    +mode : String = Bool.pick(String, String.eq(sync, "on-book"), "on-claim", sync)
    columns : String = Bool.pick(String, String.eq(version, "1"),
      "'origin' remote,'none' sync_mode,'' remote_identity", "remote,sync_mode,remote_identity")
    D.execute(db, "CREATE TEMP TABLE target AS SELECT name,base_branch," ++ columns ++ " FROM repositories WHERE name=?", [repo])
    D.execute(db, "INSERT INTO target SELECT ?,?,?,?,'' WHERE NOT EXISTS(SELECT 1 FROM target)",
      [repo, C.nonempty(base, "main"), C.nonempty(remote, "origin"), C.nonempty(mode, "on-claim")])
    found : String <- D.scalar(db, "SELECT 'yes' FROM target WHERE (?1='' OR base_branch=?1) AND (?2='' OR remote=?2) "
      ++ "AND (?3='' OR sync_mode=?3 OR (sync_mode='ff-only' AND ?3='both'))", [base, remote, mode])
    C.require(String.eq(found, "yes"), 2, "repo_exists", "Repository has different settings.")

def inspect_source(+db: U32, +root: String, repo: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    +dirs : Git.Output <- Git.run("find", [root, "-mindepth", "1", "-maxdepth", "1", "-name", "vMaster-*",
      "(", "-type", "d", "-o", "-type", "l", ")", "-printf", "%f\\0"])
    C.usage(Git.ok(dirs), "Cannot list legacy checkout root.")
    discover(db, String.split(Git.text(dirs), '\u{0}'))
    names : String <- D.scalar(db, "SELECT coalesce(group_concat(name,char(10)),'') FROM candidates", [])
    remote : String <- D.scalar(db, "SELECT remote FROM target WHERE sync_mode<>'none' OR remote_identity<>''", [])
    prepare(db, root, remote, R.names(names))
    validate(db, repo)

# Format only the public projection, before binding markers or committing.
# Room names have passed C.name and reservation states are allowlisted.
def report(db: U32, +summary: String, text: Bool) -> C.TaskIO(String):
  match text:
    case False{}:
      C.TaskIO.pure(String, summary)
    case True{}:
      D.scalar(db, "WITH report(j) AS (VALUES(?)) SELECT CASE WHEN j->>'already_imported' THEN "
        ++ "'Already imported. No changes.'||char(10)||'Rooms: '||(j->>'checkouts') "
        ++ "ELSE CASE WHEN j->>'dry_run' THEN 'Import preview. No changes.' ELSE 'Import complete.' END "
        ++ "||char(10)||'Rooms: '||coalesce((SELECT group_concat(value, ', ') FROM json_each(j,'$.rooms')), 'none') "
        ++ "||char(10)||'Missing clones: '||coalesce((SELECT group_concat(value, ', ') FROM json_each(j,'$.missing')), 'none') "
        ++ "||char(10)||'Active reservations: '||coalesce((SELECT group_concat((value->>'room')||' ('||(value->>'state')||')', ', ') "
        ++ "FROM json_each(j,'$.reservations')), 'none') END "
        ++ "||char(10)||'History events: '||(j->>'events')||char(10)||CASE "
        ++ "WHEN j->>'already_imported' OR NOT (j->>'dry_run') THEN 'Check doctor, status and history before booking.' "
        ++ "WHEN j->>'leases' THEN 'Finish all reservations with the Python client, then preview again.' "
        ++ "ELSE 'Stop all Python writers, back up the final file and preview it again.'||char(10)"
        ++ "||'Repeat with --legacy-stopped to import.' END FROM report", [summary])

def plan(+db: U32, +repo: String, +root: String, +hash: String, +preview: Bool, text: Bool, prior: String) -> C.TaskIO(String):
  match prior:
    case "":
      do C.TaskIO<String>:
        inspect_source(db, root, repo)
        summary : String <- D.scalar(db, "SELECT json_object('sha256',?,'checkouts',(SELECT count(*) FROM candidates),"
          ++ "'rooms',json((SELECT json_group_array(name ORDER BY name) FROM candidates)),"
          ++ "'missing',json((SELECT json_group_array(name ORDER BY name) FROM candidates WHERE present=0)),"
          ++ "'reservations',json((SELECT json_group_array(json_object('room',name,'state',state) ORDER BY name) FROM old_leases)),"
          ++ "'leases',(SELECT count(*) FROM old_leases),'events',(SELECT count(*) FROM old_events),"
          ++ "'already_imported',json('false'),'dry_run',json(?))", [hash, Bool.pick(String, preview, "true", "false")])
        out : String <- report(db, summary, text)
        Bool.pick(C.TaskIO(Unit), preview, C.TaskIO.pure(Unit, Unit{}), save(db, repo, root, hash))
        return out
    case result:
      report(db, result, text)

def content(pair: File & Result<&1, &1, U32 & String, String>) -> C.TaskIO(String):
  (file, result) = pair
  do C.TaskIO<String>:
    C.lift(Unit, File.close(file))
    C.checked(String, result, "Cannot read legacy file.")

def read_sized(pair: File & Result<&1, &1, U32 & String, U32>) -> C.TaskIO(String):
  (file, result) = pair
  match result:
    case Fail{_}:
      do C.TaskIO<String>:
        C.lift(Unit, File.close(file))
        C.fail(String, 1, "io_error", "Cannot determine legacy file size.")
    case Done{size}:
      do C.TaskIO<String>:
        data : File & Result<&1, &1, U32 & String, String> <- C.lift(File & Result<&1, &1, U32 & String, String>, File.read(file, size))
        content(data)

def read(path: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    opened : Result<&1, &1, U32 & String, File> <- C.lift(Result<&1, &1, U32 & String, File>, File.open(path, "r"))
    file : File <- C.checked(File, opened, "Cannot open legacy file.")
    sized : File & Result<&1, &1, U32 & String, U32> <- C.lift(File & Result<&1, &1, U32 & String, U32>, File.size(file))
    read_sized(sized)

# The source is checked before any upgrade or registration. A preview
# writes only TEMP tables, including on a pre-v5 pool.
def run(+db: U32, +a: A.Args, +repo: String, +root: String, +doc: String, +preview: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    D.exec(db, "PRAGMA temp_store=MEMORY")
    parse(db, doc)
    active : String <- D.scalar(db, "SELECT 'yes' FROM old_leases LIMIT 1", [])
    C.require(Bool.not(A.has(a, "--legacy-stopped")) || String.is_empty(active), 2, "legacy_reservations",
      "Finish all Python reservations before importing. Run without --legacy-stopped to preview.")
    # A deferred transaction keeps Git inspection outside the writer lock.
    # SQLite refuses promotion if another writer changed the snapshot.
    D.exec(db, "BEGIN")
    +version : String <- Schema.version(db)
    Bool.pick(C.TaskIO(Unit), preview, C.TaskIO.pure(Unit, Unit{}), Schema.upgrade(db, version))
    settings(db, a, repo, version)
    +hash : String = Digest.sum(doc)
    prior : String <- Bool.pick(C.TaskIO(String), preview && C.contains(["1", "2"], version),
      C.TaskIO.pure(String, ""), previous(db, repo, root, hash, preview))
    tty : Bool <- C.lift(Bool, TtyOs.stdout_tty())
    out : String <- plan(db, repo, root, hash, preview, tty && Bool.not(A.has(a, "--json")), prior)
    D.exec(db, "COMMIT")
    return out

def existing(+a: A.Args, path: String, repo: String, root: String, doc: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +db : U32 <- Discovery.locate(path, R.open)
    C.finally(String, run(db, a, repo, root, doc, Bool.not(A.has(a, "--legacy-stopped"))), D.close(db))

def destination(+a: A.Args, +path: String, +repo: String, +root: String, +doc: String, fresh: Bool) -> C.TaskIO(String):
  match fresh:
    case False{}:
      existing(a, path, repo, root, doc)
    case True{}:
      do C.TaskIO<String>:
        C.usage(A.has(a, "--pool"), "Use --pool PATH to import into a new pool.")
        +memory : U32 <- D.open(":memory:")
        report : String <- C.finally(String, (do C.TaskIO<String>:
          R.install(memory, path, "", "", "0")
          run(memory, a, repo, root, doc, True{})
        ), D.close(memory))
        Bool.pick(C.TaskIO(String), A.has(a, "--legacy-stopped"), (do C.TaskIO<String>:
          initialized : String <- R.init(path, "", "")
          existing(a, path, repo, root, doc)
        ), C.TaskIO.pure(String, report))

# A trailing slash makes test -L follow a directory link.
def strip_slashes(reversed: String) -> String:
  match reversed:
    case SCon{'/', rest}:
      strip_slashes(rest)
    case other:
      String.reverse(other)

def import_pool(+a: A.Args, +path: String, +file: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +repo : String <- A.required(a, "--repo")
    C.name(repo)
    +remote : String = C.nonempty(A.get(a, "--remote"), "origin")
    C.name(remote)
    Git.validate_branch(remote)
    Git.validate_branch(C.nonempty(A.get(a, "--base-branch"), "main"))
    C.usage(C.contains(["", "on-book", "both", "none"], A.get(a, "--sync")), "Use --sync on-book, both or none.")
    +raw : String <- A.required(a, "--root")
    link : Bool <- Git.test("-L", strip_slashes(String.reverse(raw)))
    +root : String <- Git.canonical(raw)
    dir : Bool <- Git.test("-d", root)
    regular : Bool <- Git.test("-f", file)
    C.usage(Bool.not(link) && dir && regular, "Expected a checkout directory and a JSON file.")
    +doc : String <- read(file)
    C.require(Bool.not(String.is_empty(doc) || String.contains(doc, "\u{0}")), 2, "invalid_import", "Empty or invalid import file.")
    exists : Bool <- Git.test("-e", C.nonempty(path, ".") ++ "/.repo-pool-bend/pool.db")
    destination(a, path, repo, root, doc, Bool.not(String.is_empty(path) || exists))
