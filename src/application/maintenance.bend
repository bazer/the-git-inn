import Base
import ./common.bend as C
import ./room.bend as Room
import ../terminal/display.bend as Display
import ../domain/readiness.bend as G
import ../git/local.bend as Git
import ../git/sync.bend as Sync
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../storage/schema.bend as Schema

# Never open a session lock. Its name is derived from a private session,
# and the file can outlive every booking made with that identity.
def locks(+db: U32) -> C.TaskIO(String):
  do C.TaskIO<String>:
    root : String <- D.scalar(db, "SELECT root FROM settings", [])
    +files : Git.Output <- Git.run("find", [root ++ "/.repo-pool-bend", "-maxdepth", "1",
      "-type", "f", "-name", "session-*.db", "(", "-mmin", "+60", "-printf", "o", "-o", "-printf", "n", ")"])
    count : String = Bool.pick(String, Git.ok(files), Git.text(files), "?")
    D.scalar(db, "SELECT json_object('scope','pool','total',CASE WHEN ?1<>'?' THEN length(?1) END,"
      ++ "'old',CASE WHEN ?1<>'?' THEN length(replace(?1,'n','')) END,'threshold_minutes',60,"
      ++ "'next','Keep persistent session locks. Age cannot establish inactivity.')", [count])

# Process output is decoded as UTF-8. Never turn replacement characters
# or invisible direction controls into actionable branch names.
def visible(+c: Char) -> Bool:
  +n = Char.to_u32(c)
  Char.is_eq(Display.safe_char(c), c) && Bool.not(U32.is_eq(n, 65533) || U32.is_eq(n, 1564)
    || (U32.is_ge(n, 8203) && U32.is_le(n, 8207)) || (U32.is_ge(n, 8288) && U32.is_le(n, 8303))
    || U32.is_eq(n, 65279))

# Ref names cannot contain tabs or newlines. Match the complete record,
# including its object ID, against Git's reachability walk.
def branch(+db: U32, fields: +List<String>, +base: String, +current: String, merged: Bool) -> C.TaskIO(String):
  match fields:
    case +ref <> tip <> "commit" <> sym <> mark <> Nil{}:
      do C.TaskIO<String>:
        C.require(List.all(~&2, ~Char, ~(c => visible(c)), String.to_list(ref))
          && String.eq(mark, Bool.pick(String, String.eq(ref, current), "*", " ")),
          4, "refs_unknown", "Unsafe branch name or inconsistent HEAD.")
        reason : String = Bool.pick(String, String.eq(ref, base), "base",
          Bool.pick(String, String.eq(ref, current), "checked_out",
          Bool.pick(String, Bool.not(String.is_empty(sym)), "symbolic",
          Bool.pick(String, merged, "fully_merged", "unmerged"))))
        D.scalar(db, "SELECT json_object('ref',?1,'tip',?2,'reason',?3,'candidate',json(CASE WHEN ?3='fully_merged' THEN 'true' ELSE 'false' END))",
          [ref, tip, reason])
    case _:
      C.fail(String, 4, "refs_unknown", "Cannot verify branch records.")

# Both walks use the same sort. Consume merged records in order so the
# comparison is linear and a changed merged record cannot pass unnoticed.
def matches(line: String, merged: +List<String>) -> Bool:
  match merged:
    case Nil{}:
      False{}
    case first <> _:
      String.eq(first, line)

def remaining(merged: +List<String>, found: Bool) -> +List<String>:
  match merged found:
    case _ <> rest True{}:
      rest
    case items _:
      items

def branches(+db: U32, lines: +List<String>, +merged: +List<String>, +base: String, +current: String) -> C.TaskIO(+List<String>):
  match lines merged:
    case Nil{} Nil{}:
      C.TaskIO.pure(+List<String>, [])
    case Nil{} _:
      C.fail(+List<String>, 4, "refs_unknown", "Branches changed during inspection.")
    case +line <> rest +subset:
      do C.TaskIO<+List<String>>:
        +found : Bool = matches(line, subset)
        row : String <- branch(db, String.split(line, '\t'), base, current, found)
        tail : +List<String> <- branches(db, rest, remaining(subset, found), base, current)
        return row <> tail

def refs(path: String, filter: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +result : Git.Output <- Git.git(path, ["for-each-ref", "--sort=refname",
      "--format=%(refname)%09%(objectname)%09%(objecttype)%09%(symref)%09%(HEAD)", filter, "refs/heads/"])
    C.require(Git.ok(result), 4, "refs_unknown", "Cannot inspect branches.")
    return Git.line(result)

def unknown(db: U32, reason: String) -> C.TaskIO(String):
  D.scalar(db, "SELECT json_object('reason',?,'comparison_ref',null,'base_tip',null,'upstream',null,'upstream_tip',null,'branches',json_array())", [reason])

def stable(first: G.Snapshot, +again: G.Snapshot) -> Bool:
  G.Snapshot{G.Info{current, _, head, oid}, G.Tracking{_, _, tip, _, _}} = first
  G.Snapshot{G.Info{branch2, _, head2, oid2}, G.Tracking{_, _, tip2, _, _}} = again
  G.ok(G.clean(again)) && String.eq(current, branch2) && String.eq(head, head2) && String.eq(oid, oid2) && String.eq(tip, tip2)

def tracked(s: G.Snapshot) -> Bool:
  G.Snapshot{_, G.Tracking{_, upstream, _, _, _}} = s
  Bool.not(String.is_empty(upstream))

# A read-only status can still invoke clean filters, a filesystem monitor
# or a submodule's own Git configuration. Inspect key names only, and
# refuse those rooms before calling the shared synchronization checks.
def preflight(+path: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    # GIT_CONFIG redirects only git config, hiding the actual status settings.
    redirected : String <- C.env("GIT_CONFIG")
    C.require(String.is_empty(redirected), 4, "helpers_unknown", "Configuration probe redirected.")
    +config : Git.Output <- Git.git(path, ["config", "--includes", "--list", "--name-only"])
    +keys : String = "\n" ++ Git.text(config)
    external : String <- C.env("GIT_EXTERNAL_DIFF")
    C.require(Git.ok(config) && String.is_empty(external) && Bool.not(String.contains(keys, "\nfilter.")
      || String.contains(keys, "\ncore.fsmonitor") || String.contains(keys, "\ndiff.")
      || String.contains(keys, "\nextensions.partialclone") || String.contains(keys, ".promisor\n")
      || String.contains(keys, "\nextensions.refstorage")), 4, "helpers_unknown", "Cannot rule out Git helpers.")
    +index : Git.Output <- Git.git(path, ["-c", "core.fsmonitor=false", "ls-files", "--format=%(objectmode)"])
    C.require(Git.ok(index) && Bool.not(String.contains("\n" ++ Git.text(index), "\n160000\n")),
      4, "helpers_unknown", "Cannot rule out submodules.")

# The top-level quiet check covers HEAD and packed-refs. A prepared Git
# transaction may hold only a loose ref lock several directories down.
def idle(+path: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    quiet : Bool <- Git.quiet(path)
    +locks : Git.Output <- Git.run("find", [path ++ "/.git/refs", "(", "-name", "*.lock",
      "-o", "-type", "l", ")", "-print", "-quit"])
    C.require(quiet && Git.ok(locks) && String.is_empty(Git.text(locks)),
      4, "refs_unknown", "Cannot rule out an active Git transaction.")

def compare(+db: U32, +name: String, +path: String, +config: G.Config, +snapshot: G.Snapshot) -> C.TaskIO(String):
  G.Config{base, _, _} = config
  G.Snapshot{G.Info{+current, _, head, +oid}, G.Tracking{_, upstream, tip, _, _}} = snapshot
  do C.TaskIO<String>:
    +local : String = "refs/heads/" ++ base
    idle(path)
    +all : String <- refs(path, "--no-color")
    merged : String <- refs(path, "--merged=" ++ oid)
    shallow : Git.Output <- Git.git(path, ["rev-parse", "--is-shallow-repository"])
    override : String <- C.env("GIT_GRAFT_FILE")
    grafts : Bool <- Git.test("-e", path ++ "/.git/info/grafts")
    preflight(path)
    again : G.Snapshot <- Sync.inspect(path, config)
    last : String <- refs(path, "--no-color")
    Room.checkout(db, path, name)
    idle(path)
    C.require(String.eq(Git.line(shallow), "false") && Bool.not(grafts) && String.is_empty(override)
      && stable(snapshot, again) && String.eq(all, last) && C.contains(R.names(all),
        "refs/heads/" ++ current ++ "\t" ++ head ++ "\tcommit\t\t*"),
      4, "refs_unknown", "Checkout changed or history is incomplete.")
    rows : +List<String> <- branches(db, R.names(all), R.names(merged), local, "refs/heads/" ++ current)
    +records : String = "[" ++ String.join(rows, ",") ++ "]"
    unique : String <- D.scalar(db, "SELECT CASE WHEN count(*)=count(DISTINCT value->>'ref') "
      ++ "THEN 'yes' ELSE 'no' END FROM json_each(?)", [records])
    C.require(String.eq(unique, "yes"), 4, "refs_unknown", "Duplicate branch name.")
    D.scalar(db, "SELECT json_object('reason','verified','comparison_ref',?1,'base_tip',?2,"
      ++ "'upstream',?3,'upstream_tip',?4,'branches',json(?5))", [local, oid, upstream, tip, records])

def inspect(+db: U32, checkout: R.Checkout) -> C.TaskIO(String):
  R.Checkout{+name, +path, +config} = checkout
  do C.TaskIO<String>:
    Room.checkout(db, path, name)
    preflight(path)
    +s : G.Snapshot <- Sync.inspect(path, config)
    +reason : String = G.code(G.clean(s))
    Bool.pick(C.TaskIO(String), String.is_empty(reason) && tracked(s),
      compare(db, name, path, config, s), unknown(db, C.nonempty(reason, "upstream_unverified")))

def checked(db: U32, result: Result<&1, &1, C.Problem, String>) -> C.TaskIO(String):
  match result:
    case Done{value}:
      C.TaskIO.pure(String, value)
    case Fail{_}:
      unknown(db, "unavailable_or_changed")

def scan(+db: U32, +name: String, held: String) -> C.TaskIO(String):
  match held:
    case "":
      do C.TaskIO<String>:
        checkout : R.Checkout <- R.checkout(db, name, "")
        result : Result<&1, &1, C.Problem, String> <- C.lift(Result<&1, &1, C.Problem, String>, inspect(db, checkout))
        checked(db, result)
    case reason:
      unknown(db, reason)

def rows(+db: U32, names: +List<String>, +binding: String, +now: String) -> C.TaskIO(+List<String>):
  match names:
    case Nil{}:
      C.TaskIO.pure(+List<String>, [])
    case +name <> rest:
      do C.TaskIO<+List<String>>:
        held : String <- D.scalar(db, "SELECT CASE WHEN EXISTS(SELECT 1 FROM leases WHERE checkout=?1) THEN 'reserved' "
          ++ binding ++ " ELSE '' END", [name])
        git : String <- scan(db, name, held)
        row : String <- D.scalar(db, "SELECT json_object('repository',c.repository,'checkout',c.name,"
          ++ "'state',coalesce(l.state,'unreserved'),'operation',nullif(l.operation,''),"
          ++ "'updated_at',strftime('%Y-%m-%dT%H:%M:%fZ',l.updated_at/1000.0,'unixepoch'),"
          ++ "'stale',json(CASE WHEN ?2-l.updated_at>3600000 THEN 'true' ELSE 'false' END),"
          ++ "'git',json(?3),'next',CASE WHEN l.operation<>'' THEN 'Confirm the worker and Git have stopped. Preserve work before owner recovery.' "
          ++ "WHEN ?2-l.updated_at>3600000 THEN 'Contact the owner. A stale heartbeat does not prove abandonment.' "
          ++ "WHEN l.state IS NOT NULL THEN 'Leave this reservation with its owner.' "
          ++ "WHEN ?3->>'reason'='verified' THEN 'Keep protected branches. Recheck merged tips and ownership before acting.' "
          ++ "ELSE 'Preserve all branches. Verify the room and upstream before another preview.' END) "
          ++ "FROM checkouts c LEFT JOIN leases l ON l.checkout=c.name WHERE c.name=?1", [name, now, git])
        tail : +List<String> <- rows(db, rest, binding, now)
        return row <> tail

def human(db: U32, report: String) -> C.TaskIO(String):
  D.scalar(db, "SELECT 'Read-only maintenance preview' || char(10) || 'Pool session locks (60+ minutes / total) ' "
    ++ "|| coalesce(?1->>'$.locks.old','?') || '/' || coalesce(?1->>'$.locks.total','?') || '  ' || (?1->>'$.locks.next') "
    ++ "|| coalesce((SELECT group_concat(char(10) || (r.value->>'repository') || '/' || (r.value->>'checkout') || '  ' "
    ++ "|| (r.value->>'state') || coalesce(' ' || (r.value->>'operation'),'') || CASE WHEN r.value->>'stale' THEN ' stale' ELSE '' END "
    ++ "|| coalesce(' ' || (r.value->>'updated_at'),'') || '  ' || (r.value->>'$.git.reason') "
    ++ "|| coalesce(' ' || (r.value->>'$.git.comparison_ref') || ' ' || (r.value->>'$.git.base_tip'),'') || char(10) || '  ' || (r.value->>'next') "
    ++ "|| coalesce((SELECT group_concat(char(10) || '  ' || (b.value->>'ref') || ' ' || (b.value->>'tip') || ' ' || (b.value->>'reason'),'') "
    ++ "FROM json_each(r.value,'$.git.branches') b),''),'') FROM json_each(?1,'$.rooms') r),'')", [report])

def run(+db: U32, repo: String, json: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    D.exec(db, "PRAGMA query_only=ON")
    version : String <- Schema.version(db)
    C.require(Bool.not(String.eq(version, "1")), 2, "schema_version", "Maintenance requires tracking metadata in schema 2 or later.")
    # Reject even a booking that completed and returned during this read.
    before : String <- D.scalar(db, "SELECT CAST(data_version AS TEXT) FROM pragma_data_version", [])
    D.exec(db, "BEGIN")
    names : +List<String> <- R.candidates(db, repo, "")
    table : String <- D.scalar(db, "SELECT name FROM sqlite_master WHERE name='sessions'", [])
    binding : String = Bool.pick(String, String.is_empty(table), "",
      "WHEN EXISTS(SELECT 1 FROM sessions WHERE checkout=?1) THEN 'binding_without_lease'")
    now : Nat <- D.now(db)
    rooms : +List<String> <- rows(db, names, binding, Nat.show(now))
    files : String <- locks(db)
    D.exec(db, "COMMIT")
    after : String <- D.scalar(db, "SELECT CAST(data_version AS TEXT) FROM pragma_data_version", [])
    C.require(String.eq(before, after), 3, "pool_changed", "Pool changed during maintenance. Repeat the preview.")
    +report : String <- D.scalar(db, "SELECT json_object('locks',json(?),'rooms',json(?))", [files, "[" ++ String.join(rooms, ",") ++ "]"])
    Bool.pick(C.TaskIO(String), json, C.TaskIO.pure(String, report), human(db, report))
