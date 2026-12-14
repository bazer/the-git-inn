import Base
import ./common.bend as C
import ./rooms.bend as Rooms
import ../domain/readiness.bend as G
import ../git/local.bend as Git
import ../git/remote.bend as Remote
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../storage/schema.bend as Schema

def idle(+db: U32, +repo: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    table : String <- D.scalar(db, "SELECT name FROM sqlite_master WHERE type='table' AND name='pending_rooms'", [])
    pending : String <- Bool.pick(C.TaskIO(String), String.is_empty(table), C.TaskIO.pure(String, ""),
      D.scalar(db, "SELECT 'yes' FROM pending_rooms WHERE repository=? LIMIT 1", [repo]))
    C.require(String.is_empty(pending), 3, "repo_busy", "Finish interrupted setup or expansion before changing policy.")
    held : String <- D.scalar(db, "SELECT 'yes' FROM leases l JOIN checkouts c ON c.name=l.checkout WHERE c.repository=? LIMIT 1", [repo])
    C.require(String.is_empty(held), 3, "repo_busy", "Return all reservations in this repository first. Inspect status and recover pending operations.")

# Include the exact room set so concurrent registration or import invalidates
# validation. Version 1 has neither synchronization nor a remote binding.
def snapshot(+db: U32, repo: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    version : String <- Schema.version(db)
    fields : String = Bool.pick(String, String.eq(version, "1"), "'none','origin',''", "sync_mode,remote,remote_identity")
    D.scalar(db, "SELECT json_array(" ++ fields ++ ",base_branch,(SELECT json_group_array(json_array(name,path)) FROM "
      ++ "(SELECT name,path FROM checkouts WHERE repository=?1 ORDER BY name))) FROM repositories WHERE name=?1", [repo])

def save(+db: U32, +repo: String, before: String, +mode: String, +dry: Bool, report: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    D.exec(db, Bool.pick(String, dry, "BEGIN", "BEGIN IMMEDIATE"))
    current : String <- snapshot(db, repo)
    C.require(String.eq(current, before), 3, "repo_changed", "Repository or rooms changed. Review repo list and preview again.")
    idle(db, repo)
    Bool.pick(C.TaskIO(Unit), dry, C.TaskIO.pure(Unit, Unit{}), (do C.TaskIO<Unit>:
      v : String <- Schema.version(db)
      Schema.upgrade(db, v)
      D.execute(db, "UPDATE repositories SET sync_mode=? WHERE name=?", [mode, repo])
      # A trigger can ignore the write or replace its result without a SQL error.
      saved : String <- D.scalar(db, "SELECT 'yes' FROM repositories WHERE name=? AND sync_mode=? AND changes()=1", [repo, mode])
      C.require(String.eq(saved, "yes"), 1, "policy_not_saved", "Could not verify the new policy. Inspect repo list before retrying.")
    ))
    D.exec(db, "COMMIT")
    return report

def problem(tracking: G.Tracking) -> G.Check:
  G.Tracking{check, _, _, _, _} = tracking
  check

def validate(+path: String, +config: G.Config, enabled: Bool) -> C.TaskIO(Unit):
  match enabled:
    case False{}:
      C.TaskIO.pure(Unit, Unit{})
    case True{}:
      do C.TaskIO<Unit>:
        base : Git.Output <- Git.git(path, ["rev-parse", "--verify", "refs/heads/" ++ Remote.base(config) ++ "^{commit}"])
        tracking : G.Tracking <- Remote.inspect(path, Git.line(base), config)
        +check : G.Check = problem(tracking)
        C.require(G.ok(check), 4, G.code(check), "Verify each clone's registered fetch remote, local base and upstream. Preserve unpublished commits before retrying.")

# Keep all marker gates until the registry update commits. A booking already
# checking readiness owns its gate even before it has written a lease.
def hold(gate: R.Gate, action: C.TaskIO(String)) -> C.TaskIO(String):
  match gate:
    case R.Refused{G.Busy{}}:
      C.fail(String, 3, "busy", "A checkout operation is in progress. Wait and preview again.")
    case R.Refused{reason}:
      C.fail(String, 4, G.reason_code(reason), "Verify the registered paths and pool markers before retrying.")
    case R.Opened{handle}:
      C.finally(String, action, D.close(handle))

def rooms(names: +List<String>, +db: U32, +pool: String, +config: G.Config, +enabled: Bool, action: C.TaskIO(String)) -> C.TaskIO(String):
  match names:
    case Nil{}:
      action
    case +name <> rest:
      do C.TaskIO<String>:
        +path : String <- D.scalar(db, "SELECT path FROM checkouts WHERE name=?", [name])
        gate : R.Gate <- R.gate(path, pool, name, True{})
        hold(gate, (do C.TaskIO<String>:
          validate(path, config, enabled)
          rooms(rest, db, pool, config, enabled, action)
        ))

def change(+db: U32, +repo: String, +before: String, +mode: String, dry: Bool, report: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    idle(db, repo)
    +enabled : Bool = Bool.not(String.eq(mode, "none"))
    +identity : String <- D.scalar(db, "SELECT ?->>2", [before])
    +names : +List<String> <- R.candidates(db, repo, "")
    C.require(Bool.not(enabled) || Bool.not(String.is_empty(identity) || List.is_empty(&2, String, names)),
      2, "source_unbound", "No verifiable source. Restore the original bound rooms or use setup with a new repository and independent clones.")
    remote : String <- D.scalar(db, "SELECT ?->>1", [before])
    base : String <- D.scalar(db, "SELECT ?->>3", [before])
    pool : String <- R.pool_id(db)
    rooms(names, db, pool, G.Config{base, remote, identity}, enabled, save(db, repo, before, mode, dry, report))

def run(+db: U32, +repo: String, +mode: String, +dry: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +before : String <- snapshot(db, repo)
    C.require(Bool.not(String.is_empty(before)), 2, "repo_not_found", "Unknown repository.")
    +old : String <- D.scalar(db, "SELECT ?->>0", [before])
    +same : Bool = String.eq(old, mode) || (C.contains(["both", "ff-only"], old) && C.contains(["both", "ff-only"], mode))
    +report : String <- D.scalar(db, "SELECT json_object('repository',?,'old_sync',?,'new_sync',?,'dry_run',json(?),'changed',json(?))",
      [repo, old, Bool.pick(String, same, old, mode), Bool.pick(String, dry, "true", "false"), Bool.pick(String, dry || same, "false", "true")])
    Bool.pick(C.TaskIO(String), same, C.TaskIO.pure(String, report), change(db, repo, before, mode, dry, report))

def set_sync(+db: U32, +repo: String, +mode: String, dry: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    C.name(repo)
    C.usage(C.contains(["both", "ff-only", "on-claim", "none"], mode), "Choose both, ff-only, on-claim or none.")
    root : String <- D.scalar(db, "SELECT root FROM settings", [])
    Rooms.serialized(root, run(db, repo, mode, dry))
