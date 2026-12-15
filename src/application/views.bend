import Base
import ../terminal/display.bend as F
import ../domain/projection.bend as View
import ../domain/readiness.bend as G
import ../domain/pool.bend as P
import ../storage/registry.bend as R
import ../git/local.bend as Git
import ../git/sync.bend as Sync
import ../storage/db.bend as D
import ../storage/leases.bend as L
import ../storage/sessions.bend as B
import ./common.bend as C

def inspect(reader: Git.Reader, config: G.Config, gate: R.Gate) -> C.TaskIO(G.Snapshot):
  match gate:
    case R.Refused{reason}:
      C.TaskIO.pure(G.Snapshot, Sync.unavailable(G.Ineligible{reason}))
    case R.Opened{handle}:
      do C.TaskIO<G.Snapshot>:
        D.close(handle)
        Sync.snapshot(reader, config)

def check_binding(result: Result<&1, &1, C.Problem, B.Binding>, name: String, id: String, key: P.Credentials) -> C.TaskIO(String):
  match result:
    case Done{binding}:
      C.TaskIO.pure(String, Bool.pick(String, B.matches(binding, name, id, key), "", "unverified_session"))
    case Fail{C.Diagnostic{3, _}}:
      C.TaskIO.pure(String, "unverified_session")
    case Fail{issue}:
      C.reject(String, issue)

# A lease from an older client can be valid but have no usable session.
# Keep it occupied and make that situation visible to the operator.
def binding_note(db: U32, name: String, state: P.State) -> C.TaskIO(String):
  match state:
    case P.Free{}:
      C.TaskIO.pure(String, "")
    case P.Held{P.Lease{id, +key, _, _}, _, _}:
      do C.TaskIO<String>:
        result : Result<&1, &1, C.Problem, B.Binding> <- C.lift(Result<&1, &1, C.Problem, B.Binding>, B.lookup(db, P.owner(key)))
        check_binding(result, name, id, key)

def status_json(+db: U32, +name: String, threshold: Nat, config: G.Config, +s: G.Snapshot, files: String) -> C.TaskIO(String):
  G.Snapshot{G.Info{branch, _, head, base_head}, G.Tracking{_, upstream, tip, ahead, behind}} = s
  do C.TaskIO<String>:
    problem : String = G.code(G.ready(s, config))
    D.exec(db, "BEGIN")
    now : Nat <- D.now(db)
    +state : P.State <- L.read(db, name)
    binding : String <- binding_note(db, name, state)
    stale : String = Bool.pick(String, P.stale(state, now, threshold), "true", "false")
    json : String <- D.scalar(db, "SELECT json_object('checkout',c.name,'repository',c.repository,'path',c.path,"
      ++ "'status',coalesce(l.state,CASE WHEN ?2='' THEN 'free' ELSE 'unavailable' END),"
      ++ "'lease',json(CASE WHEN l.checkout IS NOT NULL THEN " ++ L.object_sql() ++ " END),"
      ++ "'git',json_object('branch',CASE WHEN instr(?3,l.token)>0 THEN '[private]' ELSE ?3 END,'base_branch',r.base_branch,'sync_mode',CASE r.sync_mode WHEN 'on-claim' THEN 'on-book' WHEN 'ff-only' THEN 'both' ELSE r.sync_mode END,'remote',r.remote,"
      ++ "'head',nullif(?5,''),'base_head',nullif(?6,''),'base_upstream',nullif(?7,''),'upstream_head',nullif(?8,''),"
      ++ "'ahead',cast(nullif(?9,'') AS INTEGER),'behind',cast(nullif(?10,'') AS INTEGER),'changes',CASE WHEN instr(?11,l.token)>0 THEN NULL ELSE nullif(?11,'') END),"
      ++ "'note',coalesce(nullif(?12,''),nullif(?2,'')),'stale',json(?4)) "
      ++ "FROM checkouts c JOIN repositories r ON r.name=c.repository LEFT JOIN leases l ON l.checkout=c.name WHERE c.name=?1",
      [name, problem, branch, stale, head, base_head, upstream, tip, ahead, behind, files, binding])
    D.exec(db, "COMMIT")
    return json

def read_changes(reader: Git.Reader, needed: Bool) -> C.TaskIO(String):
  match needed:
    case False{}:
      C.TaskIO.pure(String, "")
    case True{}:
      do C.TaskIO<String>:
        r : Git.Output <- Git.read(reader, ["-c", "core.quotePath=false", "status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=none"])
        return Git.line(r)

def changed_files(path: String, needed: Bool) -> C.TaskIO(String):
  read_changes(Git.Reader{path, False{}}, needed)

type Reading is Data:
  Reading{name: String, config: G.Config, snapshot: G.Snapshot, files: String}

def Outcome() -> Type:
  Result<&1, &1, C.Problem, Reading>

# A probe owns its marker connection. inspect closes it before Sync.snapshot.
# No pool handle, writer transaction or mutation enters a worker.
def probe(checkout: R.Checkout, id: String, details: Bool, guarded: Bool) -> C.TaskIO(Reading):
  R.Checkout{+name, path, +config} = checkout
  +reader : Git.Reader = Git.Reader{path, guarded}
  do C.TaskIO<Reading>:
    gate : R.Gate <- R.check_gate(reader, id, name, False{})
    +s : G.Snapshot <- inspect(reader, config, gate)
    files : String <- read_changes(reader, details && G.dirty(G.clean(s)))
    return Reading{name, config, s, files}

def prepare(xs: +List<String>, +db: U32) -> C.TaskIO(List<R.Checkout>):
  match xs:
    case Nil{}:
      C.TaskIO.pure(List<R.Checkout>, [])
    case Con{name, rest}:
      do C.TaskIO<List<R.Checkout>>:
        checkout : R.Checkout <- R.checkout(db, name, "")
        tail : List<R.Checkout> <- prepare(rest, db)
        return checkout <> tail

# Run the last probe inline. Join every fork even on failure, then consume
# the results in candidate order. A singleton never needs a channel.
def batch(xs: List<R.Checkout>, +id: String, +details: Bool, +guarded: Bool) -> IO(List<Outcome()>):
  match xs:
    case Nil{}:
      IO.pure(List<Outcome()>, [])
    case checkout <> Nil{}:
      do IO<List<Outcome()>>:
        value : Outcome() <- probe(checkout, id, details, guarded)
        return [value]
    case checkout <> rest:
      do IO<List<Outcome()>>:
        pending : Chan(Outcome()) <- IO.fork(Outcome(), probe(checkout, id, details, guarded))
        tail : List<Outcome()> <- batch(rest, id, details, guarded)
        value : Outcome() <- IO.join(Outcome(), pending)
        return value <> tail

def project(xs: List<Outcome()>, +db: U32, +threshold: Nat) -> C.TaskIO(+List<String>):
  match xs:
    case Nil{}:
      C.TaskIO.pure(+List<String>, [])
    case Fail{issue} <> _:
      C.reject(+List<String>, issue)
    case Done{Reading{name, config, s, files}} <> rest:
      do C.TaskIO<+List<String>>:
        row : String <- status_json(db, name, threshold, config, s, files)
        tail : +List<String> <- project(rest, db, threshold)
        return row <> tail

def workers(setting: String) -> Nat:
  match setting:
    case "1":
      1n
    case "2":
      2n
    case _:
      4n

def rows(fuel: Nat, xs: +List<String>, +db: U32, +id: String, +threshold: Nat, +details: Bool, +limit: Nat, +guarded: Bool) -> C.TaskIO(+List<String>):
  match fuel xs:
    case _ Nil{}:
      C.TaskIO.pure(+List<String>, [])
    case 0n _:
      C.fail(+List<String>, 1, "invalid_data", "Too many checkouts.")
    case 1n+n +names:
      do C.TaskIO<+List<String>>:
        jobs : List<R.Checkout> <- prepare(List.take(&2, String, names, limit), db)
        results : List<Outcome()> <- C.lift(List<Outcome()>, batch(jobs, id, details, guarded))
        part : +List<String> <- project(results, db, threshold)
        tail : +List<String> <- rows(n, List.drop(&2, String, names, limit), db, id, threshold, details, limit, guarded)
        return List.append(&2, String, part, tail)

def selected(+db: U32, repo: String, room: String) -> C.TaskIO(+List<String>):
  match room:
    case "":
      R.candidates(db, repo)
    case +name:
      do C.TaskIO<+List<String>>:
        checked : R.Checkout <- R.checkout(db, name, repo)
        return [name]

def status(+db: U32, repo: String, room: String, minutes: Nat, details: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +names : +List<String> <- selected(db, repo, room)
    id : String <- R.pool_id(db)
    setting : String <- C.env("REPO_POOL_INSPECTION_WORKERS")
    +guarded : Bool <- Git.guard_available()
    limit : Nat = Bool.pick(Nat, guarded, workers(setting), 1n)
    values : +List<String> <- rows(List.length(&2, String, names), names, db, id, Nat.mul(minutes, 60000n), details, limit, guarded)
    return "[" ++ String.join(values, ",") ++ "]"

# Read all leases in one SQLite snapshot. An unreserved room has not passed
# any of the Git, marker or filesystem checks required to call it free.
def fast_status(+db: U32, +repo: String, +room: String, minutes: Nat) -> C.TaskIO(String):
  do C.TaskIO<String>:
    R.repo_exists(db, repo)
    rooms : +List<String> <- Bool.pick(C.TaskIO(+List<String>), String.is_empty(room), C.TaskIO.pure(+List<String>, []), selected(db, repo, room))
    now : Nat <- D.now(db)
    D.scalar(db, "SELECT json_group_array(json_object("
      ++ "'checkout',c.name,'repository',c.repository,'path',c.path,"
      ++ "'status',coalesce(l.state,'unreserved'),"
      ++ "'lease',json(CASE WHEN l.checkout IS NOT NULL THEN " ++ L.object_sql() ++ " END),"
      ++ "'git',json_object('readiness','unchecked'),"
      ++ "'stale',json(CASE WHEN ?2-l.updated_at>CAST(?3 AS INTEGER) THEN 'true' ELSE 'false' END)"
      ++ ") ORDER BY c.name) FROM checkouts c LEFT JOIN leases l ON l.checkout=c.name "
      ++ "WHERE (?1='' OR c.repository=?1) AND (?4='' OR c.name=?4)", [repo, Nat.show(now), Nat.show(Nat.mul(minutes, 60000n)), room])

# JSON and interactive details share a single allowlist of public fields.
def event_json() -> String:
  "json_object('sequence',sequence,'at',strftime('%Y-%m-%dT%H:%M:%fZ',at/1000.0,'unixepoch'),"
  ++ "'event',kind,'repository',repository,'checkout',checkout,'reservation_id',reservation_id,'owner',owner,'task',task,'operation',operation,"
  ++ "'id',CASE WHEN source_id IS NOT NULL THEN 'legacy-'||sequence END,"
  ++ "'error',nullif(error,''),'head',nullif(head,'')" ++ View.token_column(View.history()) ++ ")"

def event_source() -> String:
  " FROM events e JOIN checkouts c ON c.name=e.checkout "

def filters() -> String:
  "WHERE (?1='' OR c.repository=?1) AND (?2='' OR checkout=?2) AND (?3='' OR e.owner=?3) "
  ++ "AND (?4='1' OR kind NOT IN ('claim_started','claim_resumed','release_started')) "
  ++ "AND (?5='1' OR kind<>'heartbeat') AND (?7='' OR sequence<CAST(?7 AS INTEGER)) "

def arguments(repo: String, checkout: String, owner: String, details: Bool,
              beats: Bool, +limit: Nat, before: String) -> List<String>:
  [repo, checkout, owner, Bool.pick(String, details, "1", "0"), Bool.pick(String, beats, "1", "0"),
   Bool.pick(String, Nat.is_eq(limit, 0n), "-1", Nat.show(limit)), before]

def history(+db: U32, +repo: String, checkout: String, owner: String, details: Bool,
            beats: Bool, limit: Nat, before: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    R.repo_exists(db, repo)
    D.scalar(db, "SELECT json_group_array(" ++ event_json() ++ ") FROM (SELECT e.*,c.repository"
      ++ event_source() ++ filters() ++ "ORDER BY sequence DESC LIMIT ?6)",
      arguments(repo, checkout, owner, details, beats, limit, before))

def detail(db: U32, sequence: String) -> C.TaskIO(String):
  D.scalar(db, "SELECT json_pretty(" ++ event_json() ++ ")" ++ event_source() ++ "WHERE sequence=CAST(? AS INTEGER)", [sequence])

def diagnosis(report: String, healthy: Bool) -> C.TaskIO(String):
  match healthy:
    case True{}:
      C.TaskIO.pure(String, report)
    case False{}:
      C.reject(String, C.Unhealthy{report})

def health(db: U32, state: String) -> C.TaskIO(String):
  D.scalar(db, "SELECT json_group_array(issue) FROM ("
      ++ "SELECT 'sqlite_integrity' issue FROM pragma_integrity_check WHERE integrity_check<>'ok' "
      ++ "UNION ALL SELECT 'foreign_key' FROM pragma_foreign_key_check "
      ++ "UNION ALL SELECT (value->>'checkout')||' '||(value->>'status')||' '||coalesce(value->>'$.lease.error',value->>'note','') "
      ++ "FROM json_each(?1) WHERE value->>'status' IN ('blocked','claiming','releasing','unavailable') "
      ++ "OR value->>'note' IN ('unavailable','busy','binding_incomplete','binding_changed','unverified_session','remote_changed','upstream_invalid','base_ahead','git_failed') "
      ++ "UNION ALL SELECT (value->>'checkout')||' stale' FROM json_each(?1) WHERE value->>'stale')", [state])

def doctor(+db: U32, json: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    state : String <- status(db, "", "", 60n, False{})
    +issues : String <- health(db, state)
    +ok : Bool = String.eq(issues, "[]")
    +report : String <- D.scalar(db, "SELECT json_object('healthy',json(?),'issues',json(?),'name',name,'root',root,"
      ++ "'database',root||'/.repo-pool-bend/pool.db','time_zone',time_zone) FROM settings", [Bool.pick(String, ok, "true", "false"), issues])
    text : String <- D.scalar(db, "SELECT (?1->>'name')||CASE WHEN ?1->>'healthy' THEN '  Healthy' ELSE '  Needs attention' END "
      ++ "||coalesce((SELECT group_concat('  '||value,'  ') FROM json_each(?1,'$.issues')),'')", [report])
    diagnosis(Bool.pick(String, json, report, F.safe(text)), ok)
