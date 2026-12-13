import Base
import ../src/domain/projection.bend as View
import ../src/domain/pool.bend as P
import ./equality.bend as Eq
import ./LAWS.bend as Laws

def Laws.no_takeover(lease, phase, updated, other, ready):
  {==}

def Laws.rejection_preserves_state(before, reason):
  {==}

law and_false:
  for b: Bool
  {Bool.and(b, False{}) == False{} : Bool}

def and_false(b):
  match b:
    case True{}:
      {==}
    case False{}:
      {==}

def Laws.wrong_owner(lease, phase, updated, key, action, now, mismatch):
  %Equal.sym(Bool, String.eq(P.owner(P.key_of(lease)), P.owner(key)), False{}, mismatch) :
    {P.check(_ && String.eq(P.token(P.key_of(lease)), P.token(key)), lease, phase, action, now)
      == P.Rejected{P.NotOwner{}} : P.Decision}
  {==}

def Laws.wrong_token(lease, phase, updated, key, action, now, mismatch):
  %Equal.sym(Bool, String.eq(P.token(P.key_of(lease)), P.token(key)), False{}, mismatch) :
    {P.check(String.eq(P.owner(P.key_of(lease)), P.owner(key)) && _, lease, phase, action, now)
      == P.Rejected{P.NotOwner{}} : P.Decision}
  +same = String.eq(P.owner(P.key_of(lease)), P.owner(key))
  Equal.cong(Bool, P.Decision, b => P.check(b, lease, phase, action, now),
    Bool.and(same, False{}), False{}, and_false(same))

law same_key:
  for +key: P.Credentials
  {P.matches(key, key) == True{} : Bool}

def same_key(key):
  %Equal.sym(Bool, String.eq(P.owner(key), P.owner(key)), True{}, Eq.text_refl(P.owner(key))) :
    {_ && String.eq(P.token(key), P.token(key)) == True{} : Bool}
  Eq.text_refl(P.token(key))

# Eliminate the credential comparison once for all authenticated transitions.
law as_owner:
  for +lease: P.Lease
  for +phase: P.Phase
  for updated: Nat
  for +action: P.Action
  for +now: Nat
  {P.act(P.Held{lease, phase, updated}, P.key_of(lease), action, now)
    == P.authorized(lease, phase, action, now) : P.Decision}

def as_owner(lease, phase, updated, action, now):
  Equal.cong(Bool, P.Decision, b => P.check(b, lease, phase, action, now),
    P.matches(P.key_of(lease), P.key_of(lease)), True{}, same_key(P.key_of(lease)))

def Laws.heartbeat_only_refreshes_time(lease, phase, updated, now):
  as_owner(lease, phase, updated, P.Heartbeat{}, now)

def Laws.start_claim(lease, valid):
  Equal.cong(Bool, P.Decision, b => P.start(lease, True{}, b),
    P.valid(lease), True{}, valid)

def Laws.unready_cannot_start(lease, valid):
  Equal.cong(Bool, P.Decision, b => P.start(lease, False{}, b),
    P.valid(lease), True{}, valid)

def Laws.claim_succeeds(lease, updated, now):
  as_owner(lease, P.Pending{P.Claim{}}, updated, P.Finish{P.Claim{}, P.Success{}}, now)

def Laws.begin_release(lease, phase, updated, now):
  as_owner(lease, phase, updated, P.BeginRelease{}, now)

def Laws.release_succeeds(lease, updated, now):
  as_owner(lease, P.Pending{P.Release{}}, updated, P.Finish{P.Release{}, P.Success{}}, now)

def Laws.failure_retains_lease(lease, op, updated, now):
  match op:
    case P.Claim{}:
      as_owner(lease, P.Pending{P.Claim{}}, updated, P.Finish{P.Claim{}, P.Failure{}}, now)
    case P.Release{}:
      as_owner(lease, P.Pending{P.Release{}}, updated, P.Finish{P.Release{}, P.Failure{}}, now)

law resume_same_task:
  for +lease: P.Lease
  for +now: Nat
  {P.resume(lease, now, String.eq(P.task_of(lease), P.task_of(lease)), True{})
    == P.Applied{P.Held{lease, P.Pending{P.Claim{}}, now}, P.ClaimResumed{}} : P.Decision}

def resume_same_task(lease, now):
  Equal.cong(Bool, P.Decision, b => P.resume(lease, now, b, True{}),
    String.eq(P.task_of(lease), P.task_of(lease)), True{}, Eq.text_refl(P.task_of(lease)))

def Laws.resume_after_crash(lease, updated, now):
  %resume_same_task(lease, now) :
    {P.act(P.Held{lease, P.Pending{P.Claim{}}, updated}, P.key_of(lease),
           P.Resume{P.task_of(lease), True{}}, now) == _ : P.Decision}
  as_owner(lease, P.Pending{P.Claim{}}, updated, P.Resume{P.task_of(lease), True{}}, now)

def Laws.resume_after_failure(lease, updated, now):
  %resume_same_task(lease, now) :
    {P.act(P.Held{lease, P.Blocked{P.Claim{}}, updated}, P.key_of(lease),
           P.Resume{P.task_of(lease), True{}}, now) == _ : P.Decision}
  as_owner(lease, P.Blocked{P.Claim{}}, updated, P.Resume{P.task_of(lease), True{}}, now)

def Laws.wrong_task(lease, phase, updated, task, ready, now, mismatch):
  %Equal.sym(P.Decision, P.act(P.Held{lease, phase, updated}, P.key_of(lease),
      P.Resume{task, ready}, now), P.authorized(lease, phase, P.Resume{task, ready}, now),
      as_owner(lease, phase, updated, P.Resume{task, ready}, now)) :
    {_ == P.Rejected{P.CannotResume{}} : P.Decision}
  %Equal.sym(Bool, String.eq(P.task_of(lease), task), False{}, mismatch) :
    {P.resume(lease, now, P.resumable(phase) && _, ready)
      == P.Rejected{P.CannotResume{}} : P.Decision}
  Equal.cong(Bool, P.Decision, b => P.resume(lease, now, b, ready),
    P.resumable(phase) && False{}, False{}, and_false(P.resumable(phase)))

law resume_identity:
  for +lease: P.Lease
  for phase: P.Phase
  for updated: Nat
  for now: Nat
  for allowed: Bool
  for ready: Bool
  {Laws.identity(P.next(P.Held{lease, phase, updated}, P.resume(lease, now, allowed, ready)))
    == Some{lease} : Maybe<P.Lease>}

def resume_identity(lease, phase, updated, now, allowed, ready):
  match allowed ready:
    case False{} _:
      {==}
    case True{} False{}:
      {==}
    case True{} True{}:
      {==}

law finish_identity:
  for +lease: P.Lease
  for updated: Nat
  for now: Nat
  for +phase: P.Phase
  for +op: P.Operation
  for +result: P.ResultOfSync
  {Laws.identity(P.next(P.Held{lease, phase, updated}, P.finish(lease, now, phase, op, result)))
    == Laws.expected(lease, True{}, P.Finish{op, result}, phase) : Maybe<P.Lease>}

def finish_identity(lease, updated, now, phase, op, result):
  match phase op result:
    case P.Pending{P.Claim{}} P.Claim{} P.Success{}:
      {==}
    case P.Pending{P.Claim{}} P.Claim{} P.Failure{}:
      {==}
    case P.Pending{P.Release{}} P.Release{} P.Success{}:
      {==}
    case P.Pending{P.Release{}} P.Release{} P.Failure{}:
      {==}
    case P.Pending{P.Claim{}} P.Release{} _:
      {==}
    case P.Pending{P.Release{}} P.Claim{} _:
      {==}
    case P.Claimed{} _ _:
      {==}
    case P.Blocked{_} _ _:
      {==}

law checked_identity:
  for +lease: P.Lease
  for +phase: P.Phase
  for updated: Nat
  for now: Nat
  for +allowed: Bool
  for +action: P.Action
  {Laws.identity(P.next(P.Held{lease, phase, updated}, P.check(allowed, lease, phase, action, now)))
    == Laws.expected(lease, allowed, action, phase) : Maybe<P.Lease>}

def checked_identity(lease, phase, updated, now, allowed, action):
  match allowed action:
    case False{} _:
      {==}
    case True{} P.Heartbeat{}:
      {==}
    case True{} P.Resume{task, ready}:
      resume_identity(lease, phase, updated, now,
        P.resumable(phase) && String.eq(P.task_of(lease), task), ready)
    case True{} P.BeginRelease{}:
      {==}
    case True{} P.Finish{op, result}:
      finish_identity(lease, updated, now, phase, op, result)

def Laws.lease_lifetime(lease, phase, updated, key, action, now):
  checked_identity(lease, phase, updated, now, P.matches(P.key_of(lease), key), action)

def Laws.auto_skips_unavailable(skipped, rest, lease, valid):
  match skipped:
    case Nil{}:
      {==}
    case Con{Laws.Busy{name, current, phase, updated, ready}, xs}:
      Laws.auto_skips_unavailable(xs, rest, lease, valid)
    case Con{Laws.Unready{name}, xs}:
      %Equal.sym(Bool, P.valid(lease), True{}, valid) :
        {P.select(name, P.start(lease, False{}, _), u => P.auto(Laws.prefix(xs, rest), lease))
          == P.auto(rest, lease) : P.Selection}
      Laws.auto_skips_unavailable(xs, rest, lease, valid)

def Laws.auto_exhausted(skipped, lease, valid):
  Laws.auto_skips_unavailable(skipped, [], lease, valid)

def Laws.auto_stops_at_first_ready(name, rest, lease, valid):
  %Equal.sym(Bool, P.valid(lease), True{}, valid) :
    {P.select(name, P.start(lease, True{}, _), u => P.auto(rest, lease))
      == P.Selected{name, P.Held{lease, P.Pending{P.Claim{}}, P.started_at(lease)},
                    P.ClaimStarted{}} : P.Selection}
  {==}

def Laws.phase_roundtrip(phase):
  match phase:
    case P.Pending{P.Claim{}}:
      {==}
    case P.Pending{P.Release{}}:
      {==}
    case P.Claimed{}:
      {==}
    case P.Blocked{P.Claim{}}:
      {==}
    case P.Blocked{P.Release{}}:
      {==}

def Laws.free_rejects_actions(key, action, now):
  {==}

def Laws.invalid_lease_rejected(lease, ready, invalid):
  match ready:
    case True{}:
      Equal.cong(Bool, P.Decision, b => P.start(lease, True{}, b),
        P.valid(lease), False{}, invalid)
    case False{}:
      Equal.cong(Bool, P.Decision, b => P.start(lease, False{}, b),
        P.valid(lease), False{}, invalid)

def Laws.wrong_completion_rejected(lease, now, pending, result):
  match pending:
    case P.Claim{}:
      {==}
    case P.Release{}:
      {==}

def Laws.blocked_needs_retry(lease, now, blocked, op, result):
  {==}

def Laws.duplicate_completion_rejected(lease, now, op, result):
  {==}

# Additional checks on decisions and output projections.
law accepted_event:
  for state: P.State
  for +entry: P.LeaseEvent
  {P.event(P.Applied{state, entry}) == Some{entry} : Maybe<P.LeaseEvent>}

def accepted_event(state, entry):
  {==}

law no_rejected_event:
  for reason: P.Reason
  {P.event(P.Rejected{reason}) == None{} : Maybe<P.LeaseEvent>}

def no_rejected_event(reason):
  {==}

law saved_stops_search:
  for state: P.State
  for entry: P.LeaseEvent
  {P.skip(P.Applied{state, entry}) == False{} : Bool}

def saved_stops_search(state, entry):
  {==}

law public_status:
  {View.token_column(View.status(False{})) == "" : String}

def public_status():
  {==}

law public_history:
  {View.token_column(View.history()) == "" : String}

def public_history():
  {==}

# Specify the journal independently of the state update. These laws pin
# the event kind even if a transition still returns the correct next state.
def start_event(ready: Bool, valid: Bool) -> Maybe<P.LeaseEvent>:
  match ready valid:
    case True{} True{}:
      Some{P.ClaimStarted{}}
    case _ _:
      None{}

law start_journal:
  for lease: P.Lease
  for +ready: Bool
  for +valid: Bool
  {P.event(P.start(lease, ready, valid)) == start_event(ready, valid) : Maybe<P.LeaseEvent>}

def start_journal(lease, ready, valid):
  match ready valid:
    case True{} True{}:
      {==}
    case True{} False{}:
      {==}
    case False{} True{}:
      {==}
    case False{} False{}:
      {==}

def retry_event(allowed: Bool, ready: Bool) -> Maybe<P.LeaseEvent>:
  match allowed ready:
    case True{} True{}:
      Some{P.ClaimResumed{}}
    case _ _:
      None{}

law retry_journal:
  for lease: P.Lease
  for now: Nat
  for +allowed: Bool
  for +ready: Bool
  {P.event(P.resume(lease, now, allowed, ready)) == retry_event(allowed, ready) : Maybe<P.LeaseEvent>}

def retry_journal(lease, now, allowed, ready):
  match allowed ready:
    case False{} _:
      {==}
    case True{} False{}:
      {==}
    case True{} True{}:
      {==}

def sync_event(op: P.Operation, result: P.ResultOfSync) -> P.LeaseEvent:
  match op result:
    case P.Claim{} P.Success{}:
      P.ClaimFinished{}
    case P.Release{} P.Success{}:
      P.Released{}
    case failed P.Failure{}:
      P.Failed{failed}

law sync_journal:
  for lease: P.Lease
  for now: Nat
  for +op: P.Operation
  for +result: P.ResultOfSync
  {P.event(P.finish(lease, now, P.Pending{op}, op, result))
    == Some{sync_event(op, result)} : Maybe<P.LeaseEvent>}

def sync_journal(lease, now, op, result):
  match op result:
    case P.Claim{} P.Success{}:
      {==}
    case P.Claim{} P.Failure{}:
      {==}
    case P.Release{} P.Success{}:
      {==}
    case P.Release{} P.Failure{}:
      {==}
