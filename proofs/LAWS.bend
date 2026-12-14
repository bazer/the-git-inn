import Base
import ../src/domain/phase.bend as Phase
import ../src/domain/pool.bend as P

# A competing claim cannot replace any reservation, however old its heartbeat.
law no_takeover:
  for lease: P.Lease
  for phase: P.Phase
  for updated: Nat
  for other: P.Lease
  for ready: Bool
  {P.claim(P.Held{lease, phase, updated}, other, ready)
    == P.Rejected{P.Reserved{}} : P.Decision}

law rejection_preserves_state:
  for +before: P.State
  for reason: P.Reason
  {P.next(before, P.Rejected{reason}) == before : P.State}

# These two laws cover every action, including an internal completion.
law wrong_owner:
  for +lease: P.Lease
  for phase: P.Phase
  for updated: Nat
  for +key: P.Credentials
  for action: P.Action
  for now: Nat
  for mismatch: {String.eq(P.owner(P.key_of(lease)), P.owner(key)) == False{} : Bool}
  {P.act(P.Held{lease, phase, updated}, key, action, now)
    == P.Rejected{P.NotOwner{}} : P.Decision}

law wrong_token:
  for +lease: P.Lease
  for phase: P.Phase
  for updated: Nat
  for +key: P.Credentials
  for action: P.Action
  for now: Nat
  for mismatch: {String.eq(P.token(P.key_of(lease)), P.token(key)) == False{} : Bool}
  {P.act(P.Held{lease, phase, updated}, key, action, now)
    == P.Rejected{P.NotOwner{}} : P.Decision}

law heartbeat_only_refreshes_time:
  for +lease: P.Lease
  for +phase: P.Phase
  for updated: Nat
  for +now: Nat
  {P.act(P.Held{lease, phase, updated}, P.key_of(lease), P.Heartbeat{}, now)
    == P.Applied{P.Held{lease, phase, now}, P.HeartbeatRecorded{}} : P.Decision}

law start_claim:
  for +lease: P.Lease
  for valid: {P.valid(lease) == True{} : Bool}
  {P.claim(P.Free{}, lease, True{})
    == P.Applied{P.Held{lease, P.Pending{P.Claim{}}, P.started_at(lease)}, P.ClaimStarted{}} : P.Decision}

law unready_cannot_start:
  for +lease: P.Lease
  for valid: {P.valid(lease) == True{} : Bool}
  {P.claim(P.Free{}, lease, False{}) == P.Rejected{P.NotReady{}} : P.Decision}

law claim_succeeds:
  for +lease: P.Lease
  for updated: Nat
  for +now: Nat
  {P.act(P.Held{lease, P.Pending{P.Claim{}}, updated}, P.key_of(lease),
         P.Finish{P.Claim{}, P.Success{}}, now)
    == P.Applied{P.Held{lease, P.Claimed{}, now}, P.ClaimFinished{}} : P.Decision}

# An owner can request release even after a crash or a failed claim.
law begin_release:
  for +lease: P.Lease
  for phase: P.Phase
  for updated: Nat
  for +now: Nat
  {P.act(P.Held{lease, phase, updated}, P.key_of(lease), P.BeginRelease{}, now)
    == P.Applied{P.Held{lease, P.Pending{P.Release{}}, now}, P.ReleaseStarted{}} : P.Decision}

law release_succeeds:
  for +lease: P.Lease
  for updated: Nat
  for now: Nat
  {P.act(P.Held{lease, P.Pending{P.Release{}}, updated}, P.key_of(lease),
         P.Finish{P.Release{}, P.Success{}}, now)
    == P.Applied{P.Free{}, P.Released{}} : P.Decision}

law failure_retains_lease:
  for +lease: P.Lease
  for +op: P.Operation
  for updated: Nat
  for +now: Nat
  {P.act(P.Held{lease, P.Pending{op}, updated}, P.key_of(lease),
         P.Finish{op, P.Failure{}}, now)
    == P.Applied{P.Held{lease, P.Blocked{op}, now}, P.Failed{op}} : P.Decision}

law resume_after_crash:
  for +lease: P.Lease
  for updated: Nat
  for +now: Nat
  {P.act(P.Held{lease, P.Pending{P.Claim{}}, updated}, P.key_of(lease),
         P.Resume{P.task_of(lease), True{}}, now)
    == P.Applied{P.Held{lease, P.Pending{P.Claim{}}, now}, P.ClaimResumed{}} : P.Decision}

law resume_after_failure:
  for +lease: P.Lease
  for updated: Nat
  for +now: Nat
  {P.act(P.Held{lease, P.Blocked{P.Claim{}}, updated}, P.key_of(lease),
         P.Resume{P.task_of(lease), True{}}, now)
    == P.Applied{P.Held{lease, P.Pending{P.Claim{}}, now}, P.ClaimResumed{}} : P.Decision}

law wrong_task:
  for +lease: P.Lease
  for +phase: P.Phase
  for updated: Nat
  for +task: String
  for ready: Bool
  for now: Nat
  for mismatch: {String.eq(P.task_of(lease), task) == False{} : Bool}
  {P.act(P.Held{lease, phase, updated}, P.key_of(lease), P.Resume{task, ready}, now)
    == P.Rejected{P.CannotResume{}} : P.Decision}

# Model the only allowed change to the identity of a held reservation.
def identity(state: P.State) -> Maybe<P.Lease>:
  match state:
    case P.Free{}:
      None{}
    case P.Held{lease, _, _}:
      Some{lease}

def after_sync(lease: P.Lease, phase: P.Phase, op: P.Operation, result: P.ResultOfSync) -> Maybe<P.Lease>:
  match phase op result:
    case P.Pending{P.Release{}} P.Release{} P.Success{}:
      None{}
    case _ _ _:
      Some{lease}

def expected(lease: P.Lease, authenticated: Bool, action: P.Action, phase: P.Phase) -> Maybe<P.Lease>:
  match authenticated action:
    case True{} P.Finish{op, result}:
      after_sync(lease, phase, op, result)
    case _ _:
      Some{lease}

law lease_lifetime:
  for +lease: P.Lease
  for +phase: P.Phase
  for +updated: Nat
  for +key: P.Credentials
  for +action: P.Action
  for now: Nat
  {identity(P.next(P.Held{lease, phase, updated},
    P.act(P.Held{lease, phase, updated}, key, action, now)))
    == expected(lease, P.matches(P.key_of(lease), key), action, phase) : Maybe<P.Lease>}

# Characterize any prefix that auto must skip, in any order.
type Skipped is Data:
  Busy{name: String, lease: P.Lease, phase: P.Phase, updated: Nat, ready: Bool}
  Unready{name: String}

def prefix(skipped: List<Skipped>, rest: List<P.Candidate>) -> List<P.Candidate>:
  match skipped:
    case Nil{}:
      rest
    case Con{Busy{name, lease, phase, updated, ready}, xs}:
      P.Candidate{name, P.Held{lease, phase, updated}, ready} <> prefix(xs, rest)
    case Con{Unready{name}, xs}:
      P.Candidate{name, P.Free{}, False{}} <> prefix(xs, rest)

law auto_skips_unavailable:
  for skipped: List<Skipped>
  for rest: List<P.Candidate>
  for +lease: P.Lease
  for +valid: {P.valid(lease) == True{} : Bool}
  {P.auto(prefix(skipped, rest), lease) == P.auto(rest, lease) : P.Selection}

law auto_exhausted:
  for skipped: List<Skipped>
  for +lease: P.Lease
  for +valid: {P.valid(lease) == True{} : Bool}
  {P.auto(prefix(skipped, []), lease) == P.NoCheckout{} : P.Selection}

# After this point, synchronization can only operate on the selected checkout.
law auto_stops_at_first_ready:
  for +name: String
  for rest: List<P.Candidate>
  for +lease: P.Lease
  for valid: {P.valid(lease) == True{} : Bool}
  {P.auto(P.Candidate{name, P.Free{}, True{}} <> rest, lease)
    == P.Selected{name, P.Held{lease, P.Pending{P.Claim{}}, P.started_at(lease)},
                  P.ClaimStarted{}} : P.Selection}

law phase_roundtrip:
  for +phase: P.Phase
  {Phase.decode(Phase.state_name(phase), Phase.operation(phase)) == Some{phase} : Maybe<P.Phase>}

law free_rejects_actions:
  for key: P.Credentials
  for action: P.Action
  for now: Nat
  {P.act(P.Free{}, key, action, now) == P.Rejected{P.NotOwner{}} : P.Decision}

law invalid_lease_rejected:
  for +lease: P.Lease
  for ready: Bool
  for invalid: {P.valid(lease) == False{} : Bool}
  {P.claim(P.Free{}, lease, ready) == P.Rejected{P.InvalidLease{}} : P.Decision}

def opposite(op: P.Operation) -> P.Operation:
  match op:
    case P.Claim{}:
      P.Release{}
    case P.Release{}:
      P.Claim{}

law wrong_completion_rejected:
  for lease: P.Lease
  for now: Nat
  for +pending: P.Operation
  for result: P.ResultOfSync
  {P.finish(lease, now, P.Pending{pending}, opposite(pending), result)
    == P.Rejected{P.UnexpectedResult{}} : P.Decision}

law blocked_needs_retry:
  for lease: P.Lease
  for now: Nat
  for blocked: P.Operation
  for op: P.Operation
  for result: P.ResultOfSync
  {P.finish(lease, now, P.Blocked{blocked}, op, result)
    == P.Rejected{P.UnexpectedResult{}} : P.Decision}

law duplicate_completion_rejected:
  for lease: P.Lease
  for now: Nat
  for op: P.Operation
  for result: P.ResultOfSync
  {P.finish(lease, now, P.Claimed{}, op, result)
    == P.Rejected{P.UnexpectedResult{}} : P.Decision}
