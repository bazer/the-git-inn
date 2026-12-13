import Base
import ../domain/projection.bend as View
import ../domain/readiness.bend as G
import ../domain/pool.bend as P
import ../storage/registry.bend as R
import ../git/local.bend as Git
import ../git/sync.bend as Sync
import ../storage/db.bend as D
import ../storage/leases.bend as L
import ./common.bend as C

def inspect(path: String, config: G.Config, gate: R.Gate) -> C.TaskIO(G.Snapshot):
  match gate:
    case R.Refused{reason}:
      C.TaskIO.pure(G.Snapshot, Sync.unavailable(G.Ineligible{reason}))
    case R.Opened{handle}:
      do C.TaskIO<G.Snapshot>:
        D.close(handle)
        Sync.inspect(path, config)

def status_json(+db: U32, +name: String, show: Bool, threshold: Nat, config: G.Config, +s: G.Snapshot, files: String) -> C.TaskIO(String):
  G.Snapshot{G.Info{branch, _, head, base_head}, G.Tracking{_, upstream, tip, ahead, behind}} = s
  do C.TaskIO<String>:
    problem : String = G.code(G.ready(s, config))
    D.exec(db, "BEGIN")
    now : Nat <- D.now(db)
    state : P.State <- L.read(db, name)
    stale : String = Bool.pick(String, P.stale(state, now, threshold), "true", "false")
    json : String <- D.scalar(db, "SELECT json_object('checkout',c.name,'repository',c.repository,'path',c.path,"
      ++ "'status',coalesce(l.state,CASE WHEN ?2='' THEN 'free' ELSE 'unavailable' END),"
      ++ "'lease',json(CASE WHEN l.checkout IS NOT NULL THEN " ++ L.object_sql(show) ++ " END),"
      ++ "'git',json_object('branch',?3,'base_branch',r.base_branch,'sync_mode',r.sync_mode,'remote',r.remote,"
      ++ "'head',nullif(?5,''),'base_head',nullif(?6,''),'base_upstream',nullif(?7,''),'upstream_head',nullif(?8,''),"
      ++ "'ahead',cast(nullif(?9,'') AS INTEGER),'behind',cast(nullif(?10,'') AS INTEGER),'changes',nullif(?11,'')),"
      ++ "'note',nullif(?2,''),'stale',json(?4)) "
      ++ "FROM checkouts c JOIN repositories r ON r.name=c.repository LEFT JOIN leases l ON l.checkout=c.name WHERE c.name=?1",
      [name, problem, branch, stale, head, base_head, upstream, tip, ahead, behind, files])
    D.exec(db, "COMMIT")
    return json

def changed_files(path: String, needed: Bool) -> C.TaskIO(String):
  match needed:
    case False{}:
      C.TaskIO.pure(String, "")
    case True{}:
      do C.TaskIO<String>:
        r : Git.Output <- Git.git(path, ["-c", "core.quotePath=false", "status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=none"])
        return Git.line(r)

def status_row(+db: U32, checkout: R.Checkout, show: Bool, threshold: Nat, details: Bool) -> C.TaskIO(String):
  R.Checkout{+name, +path, +config} = checkout
  do C.TaskIO<String>:
    id : String <- R.pool_id(db)
    gate : R.Gate <- R.gate(path, id, name, False{})
    +s : G.Snapshot <- inspect(path, config, gate)
    files : String <- changed_files(path, details && G.dirty(G.clean(s)))
    status_json(db, name, show, threshold, config, s, files)

def rows(xs: +List<String>, +db: U32, +show: Bool, +threshold: Nat, +details: Bool) -> C.TaskIO(+List<String>):
  match xs:
    case Nil{}:
      C.TaskIO.pure(+List<String>, [])
    case Con{name, rest}:
      do C.TaskIO<+List<String>>:
        checkout : R.Checkout <- R.checkout(db, name, "")
        row : String <- status_row(db, checkout, show, threshold, details)
        tail : +List<String> <- rows(rest, db, show, threshold, details)
        return row <> tail

def status(+db: U32, repo: String, show: Bool, minutes: Nat, details: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    names : +List<String> <- R.candidates(db, repo, "")
    values : +List<String> <- rows(names, db, show, Nat.mul(minutes, 60000n), details)
    return "[" ++ String.join(values, ",") ++ "]"

# Read all leases in one SQLite snapshot. An unreserved room has not passed
# any of the Git, marker or filesystem checks required to call it free.
def fast_status(+db: U32, +repo: String, minutes: Nat) -> C.TaskIO(String):
  do C.TaskIO<String>:
    R.repo_exists(db, repo)
    now : Nat <- D.now(db)
    D.scalar(db, "SELECT json_group_array(json_object("
      ++ "'checkout',c.name,'repository',c.repository,'path',c.path,"
      ++ "'status',coalesce(l.state,'unreserved'),"
      ++ "'lease',json(CASE WHEN l.checkout IS NOT NULL THEN " ++ L.object_sql(False{}) ++ " END),"
      ++ "'git',json_object('readiness','unchecked'),"
      ++ "'stale',json(CASE WHEN ?2-l.updated_at>CAST(?3 AS INTEGER) THEN 'true' ELSE 'false' END)"
      ++ ") ORDER BY c.name) FROM checkouts c LEFT JOIN leases l ON l.checkout=c.name "
      ++ "WHERE ?1='' OR c.repository=?1", [repo, Nat.show(now), Nat.show(Nat.mul(minutes, 60000n))])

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
      ++ "OR value->>'note' IN ('unavailable','busy','binding_incomplete','binding_changed','remote_changed','upstream_invalid','base_ahead','git_failed') "
      ++ "UNION ALL SELECT (value->>'checkout')||' stale' FROM json_each(?1) WHERE value->>'stale')", [state])

def doctor(+db: U32) -> C.TaskIO(String):
  do C.TaskIO<String>:
    state : String <- status(db, "", False{}, 60n, False{})
    +issues : String <- health(db, state)
    +ok : Bool = String.eq(issues, "[]")
    report : String <- D.scalar(db, "SELECT json_object('healthy',json(?),'issues',json(?),'name',name,'root',root,"
      ++ "'database',root||'/.repo-pool-bend/pool.db','time_zone',time_zone) FROM settings", [Bool.pick(String, ok, "true", "false"), issues])
    diagnosis(report, ok)
