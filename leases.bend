import Base
import ./pool.bend as P
import ./common.bend as C
import ./db.bend as D

def phase(state: String, op: String) -> C.TaskIO(P.Phase):
  match state op:
    case "claiming" "claim":
      C.TaskIO.pure(P.Phase, P.Pending{P.Claim{}})
    case "claimed" "":
      C.TaskIO.pure(P.Phase, P.Claimed{})
    case "releasing" "release":
      C.TaskIO.pure(P.Phase, P.Pending{P.Release{}})
    case "blocked" "release":
      C.TaskIO.pure(P.Phase, P.Blocked{P.Release{}})
    case "blocked" "claim":
      C.TaskIO.pure(P.Phase, P.Blocked{P.Claim{}})
    case _ _:
      C.fail(P.Phase, 1, "invalid_data", "Unrecognized lease state.")

def decode(row: List<String>) -> C.TaskIO(P.State):
  match row:
    case Nil{}:
      C.TaskIO.pure(P.State, P.Free{})
    case id <> owner <> token <> task <> start <> last <> state <> op <> Nil{}:
      do C.TaskIO<P.State>:
        p : P.Phase <- phase(state, op)
        at : Nat <- C.number(Nat.read(start))
        updated : Nat <- C.number(Nat.read(last))
        return P.Held{P.Lease{id, P.Credentials{owner, token}, task, at}, p, updated}
    case _:
      C.fail(P.State, 1, "invalid_data", "Malformed lease.")

def read(db: U32, name: String) -> C.TaskIO(P.State):
  do C.TaskIO<P.State>:
    row : List<String> <- D.row(db, "SELECT reservation_id,owner,token,task,CAST(claimed_at AS TEXT),"
      ++ "CAST(updated_at AS TEXT),state,operation FROM leases WHERE checkout=?", [name], 8n)
    decode(row)

def state_name(phase: P.Phase) -> String:
  match phase:
    case P.Pending{P.Claim{}}:
      "claiming"
    case P.Pending{P.Release{}}:
      "releasing"
    case P.Claimed{}:
      "claimed"
    case P.Blocked{_}:
      "blocked"

def operation(phase: P.Phase) -> String:
  match phase:
    case P.Pending{P.Claim{}}:
      "claim"
    case P.Blocked{P.Claim{}}:
      "claim"
    case P.Claimed{}:
      ""
    case _:
      "release"

def event_name(event: P.LeaseEvent) -> String:
  match event:
    case P.ClaimStarted{}:
      "claim_started"
    case P.ClaimResumed{}:
      "claim_resumed"
    case P.ClaimFinished{}:
      "claimed"
    case P.HeartbeatRecorded{}:
      "heartbeat"
    case P.ReleaseStarted{}:
      "release_started"
    case P.Released{}:
      "released"
    case P.Failed{_}:
      "blocked"

def reject(-A: Type, reason: P.Reason) -> C.TaskIO(A):
  match reason:
    case P.InvalidLease{}:
      C.fail(A, 2, "invalid_lease", "The lease needs an id, owner, token and task.")
    case P.Reserved{}:
      C.fail(A, 3, "reserved", "Checkout is already reserved.")
    case P.NotReady{}:
      C.fail(A, 4, "not_ready", "Checkout must be clean and on its base branch.")
    case P.NotOwner{}:
      C.fail(A, 3, "not_owner", "Owner or token does not match the reservation.")
    case P.CannotResume{}:
      C.fail(A, 3, "cannot_resume", "Only an interrupted claim for the same task can be resumed.")
    case P.UnexpectedResult{}:
      C.fail(A, 4, "unexpected_result", "Operation no longer pending.")

def one_change(db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    changed : String <- D.scalar(db, "SELECT CAST(changes() AS TEXT)", [])
    C.require(String.eq(changed, "1"), 1, "write_failed", "Expected one changed row.")

def write_held(+db: U32, name: String, state: P.State, event: P.LeaseEvent, error: String) -> C.TaskIO(Unit):
  match state event:
    case P.Held{P.Lease{id, P.Credentials{owner, token}, task, start}, +p, at} P.ClaimStarted{}:
      do C.TaskIO<Unit>:
        D.execute(db, "INSERT INTO leases(checkout,reservation_id,owner,token,task,claimed_at,updated_at,state,operation) VALUES(?,?,?,?,?,?,?,?,?)",
          [name, id, owner, token, task, Nat.show(start), Nat.show(at), state_name(p), operation(p)])
        one_change(db)
    case P.Held{P.Lease{id, _, _, _}, +p, at} change:
      do C.TaskIO<Unit>:
        D.execute(db, "UPDATE leases SET state=?1,operation=?2,updated_at=?3,"
          ++ "error=CASE WHEN ?4='heartbeat' THEN error ELSE ?5 END,"
          ++ "pulled_at=CASE WHEN ?4='claimed' AND EXISTS(SELECT 1 FROM checkouts c JOIN repositories r "
          ++ "ON r.name=c.repository WHERE c.name=?6 AND r.sync_mode='ff-only') THEN ?3 ELSE pulled_at END "
          ++ "WHERE checkout=?6 AND reservation_id=?7",
          [state_name(p), operation(p), Nat.show(at), event_name(change), error, name, id])
        one_change(db)
    case P.Free{} _:
      C.TaskIO.pure(Unit, Unit{})

# The event comes from the actual row, including on release. A failure at
# any point leaves both tables unchanged when SQLite rolls back the process.
def record(+db: U32, +name: String, now: Nat, state: P.State, +event: P.LeaseEvent, +error: String, head: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    write_held(db, name, state, event, error)
    D.execute(db, "INSERT INTO events(at,kind,error,head,checkout,reservation_id,owner,task,operation) "
      ++ "SELECT ?,?,?,?,checkout,reservation_id,owner,task,operation FROM leases WHERE checkout=?",
      [Nat.show(now), event_name(event), error, head, name])
    one_change(db)

def apply(+db: U32, +name: String, now: Nat, decision: P.Decision, error: String, head: String) -> C.TaskIO(Unit):
  match decision:
    case P.Rejected{reason}:
      reject(Unit, reason)
    case P.Applied{P.Free{}, event}:
      do C.TaskIO<Unit>:
        record(db, name, now, P.Free{}, event, error, head)
        D.execute(db, "DELETE FROM leases WHERE checkout=?", [name])
        one_change(db)
    case P.Applied{state, event}:
      record(db, name, now, state, event, error, head)

def object_sql(show: Bool) -> String:
  "json_object('checkout',l.checkout,'path',c.path,'reservation_id',l.reservation_id,'owner',l.owner,"
  ++ "'task',l.task,'state',l.state,'operation',l.operation,'error',nullif(l.error,''),"
  ++ "'pulled_at',strftime('%Y-%m-%dT%H:%M:%fZ',l.pulled_at/1000.0,'unixepoch'),"
  ++ "'claimed_at',strftime('%Y-%m-%dT%H:%M:%fZ',l.claimed_at/1000.0,'unixepoch'),"
  ++ "'updated_at',strftime('%Y-%m-%dT%H:%M:%fZ',l.updated_at/1000.0,'unixepoch')"
  ++ Bool.pick(String, show, ",'token',l.token)", ")")

def output(db: U32, name: String, show: Bool) -> C.TaskIO(String):
  D.scalar(db, "SELECT " ++ object_sql(show) ++ " FROM leases l JOIN checkouts c ON c.name=l.checkout WHERE l.checkout=?", [name])
