import Base
import ./pool.bend as P
import ./registry.bend as R
import ./local.bend as Git
import ./remote.bend as Remote
import ./sync.bend as Sync
import ./db.bend as D
import ./leases.bend as L
import ./common.bend as C

def inspect(db: U32, name: String, +path: String, config: Remote.Config, accessible: Bool) -> C.TaskIO(Sync.Snapshot):
  match accessible:
    case False{}:
      C.TaskIO.pure(Sync.Snapshot, Sync.unavailable("unavailable"))
    case True{}:
      do C.TaskIO<Sync.Snapshot>:
        +gate : U32 <- D.open(R.marker(path))
        id : String <- R.pool_id(db)
        +issue : String <- R.binding(gate, id, name)
        D.close(gate)
        Bool.pick(C.TaskIO(Sync.Snapshot), String.is_empty(issue), Sync.inspect(path, config), C.TaskIO.pure(Sync.Snapshot, Sync.unavailable(issue)))

def status_json(+db: U32, +name: String, show: Bool, threshold: Nat, config: Remote.Config, +s: Sync.Snapshot, files: String) -> C.TaskIO(String):
  Sync.Snapshot{Git.Info{branch, _, head, base_head}, Remote.Tracking{_, upstream, tip, ahead, behind}} = s
  do C.TaskIO<String>:
    problem : String = Sync.ready(s, config)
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
    accessible : Bool <- R.accessible(path)
    +s : Sync.Snapshot <- inspect(db, name, path, config, accessible)
    files : String <- changed_files(path, details && String.eq(Sync.clean(s), "dirty_checkout"))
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

def history(+db: U32, +repo: String, checkout: String, owner: String, details: Bool,
            beats: Bool, +limit: Nat, before: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    R.repo_exists(db, repo)
    D.scalar(db, "SELECT json_group_array(json_object('sequence',sequence,'at',strftime('%Y-%m-%dT%H:%M:%fZ',at/1000.0,'unixepoch'),"
      ++ "'event',kind,'repository',repository,'checkout',checkout,'reservation_id',reservation_id,'owner',owner,'task',task,'operation',operation,"
      ++ "'id',CASE WHEN source_id IS NOT NULL THEN 'legacy-'||sequence END,"
      ++ "'error',nullif(error,''),'head',nullif(head,''))) "
      ++ "FROM (SELECT e.*,c.repository FROM events e JOIN checkouts c ON c.name=e.checkout "
      ++ "WHERE (?1='' OR c.repository=?1) AND (?2='' OR checkout=?2) AND (?3='' OR e.owner=?3) "
      ++ "AND (?4='1' OR kind NOT IN ('claim_started','claim_resumed','release_started')) "
      ++ "AND (?5='1' OR kind<>'heartbeat') AND (?7='' OR sequence<CAST(?7 AS INTEGER)) ORDER BY sequence DESC LIMIT ?6)",
      [repo, checkout, owner, Bool.pick(String, details, "1", "0"), Bool.pick(String, beats, "1", "0"),
       Bool.pick(String, Nat.is_eq(limit, 0n), "-1", Nat.show(limit)), before])

def diagnosis(report: String, healthy: Bool) -> C.TaskIO(String):
  match healthy:
    case True{}:
      C.TaskIO.pure(String, report)
    case False{}:
      C.reject(String, C.Unhealthy{report})

def doctor(+db: U32) -> C.TaskIO(String):
  do C.TaskIO<String>:
    state : String <- status(db, "", False{}, 60n, False{})
    +issues : String <- D.scalar(db, "SELECT json_group_array(issue) FROM ("
      ++ "SELECT 'sqlite_integrity' issue FROM pragma_integrity_check WHERE integrity_check<>'ok' "
      ++ "UNION ALL SELECT 'foreign_key' FROM pragma_foreign_key_check "
      ++ "UNION ALL SELECT (value->>'checkout')||' '||(value->>'status')||' '||coalesce(value->>'$.lease.error',value->>'note','') "
      ++ "FROM json_each(?1) WHERE value->>'status' IN ('blocked','claiming','releasing','unavailable') "
      ++ "OR value->>'note' IN ('unavailable','binding_incomplete','binding_changed','remote_changed','upstream_invalid','base_ahead','git_failed') "
      ++ "UNION ALL SELECT (value->>'checkout')||' stale' FROM json_each(?1) WHERE value->>'stale')", [state])
    +ok : Bool = String.eq(issues, "[]")
    report : String <- D.scalar(db, "SELECT json_object('healthy',json(?),'issues',json(?),'name',name,'root',root,"
      ++ "'database',root||'/.repo-pool-bend/pool.db','time_zone',time_zone) FROM settings", [Bool.pick(String, ok, "true", "false"), issues])
    diagnosis(report, ok)
