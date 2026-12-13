import Base
import ../src/domain/pool.bend as P
import ../src/domain/session.bend as S
import ./equality.bend as Eq

def searches(choice: S.Booking) -> Bool:
  match choice:
    case S.Search{}:
      True{}
    case _:
      False{}

law no_second_search:
  for allowed: Bool
  for same: Bool
  for phase: P.Phase
  {searches(S.repeat(allowed, same, phase)) == False{} : Bool}

def no_second_search(allowed, same, phase):
  match allowed same phase:
    case False{} _ _:
      {==}
    case True{} False{} _:
      {==}
    case True{} True{} P.Claimed{}:
      {==}
    case True{} True{} P.Pending{_}:
      {==}
    case True{} True{} P.Blocked{_}:
      {==}

law saved_stops_booking:
  for key: S.SessionKey
  for snapshot: S.Snapshot
  for repo: String
  for task: String
  {searches(S.book(key, Some{snapshot}, repo, task)) == False{} : Bool}

def saved_stops_booking(key, snapshot, repo, task):
  match snapshot:
    case S.Snapshot{binding, actual, name, P.Free{}}:
      {==}
    case S.Snapshot{binding, +actual, name, P.Held{+lease, +phase, updated}}:
      no_second_search(S.verified(key, S.Snapshot{binding, actual, name, P.Held{lease, phase, updated}}),
        String.eq(actual, repo) && String.eq(P.task_of(lease), task), phase)

law identical_booking:
  for +repo: String
  for +task: String
  {S.repeat(True{}, String.eq(repo, repo) && String.eq(task, task), P.Claimed{}) == S.Reuse{} : S.Booking}

def identical_booking(repo, task):
  %Equal.sym(Bool, String.eq(repo, repo), True{}, Eq.text_refl(repo)) :
    {S.repeat(True{}, _ && String.eq(task, task), P.Claimed{}) == S.Reuse{} : S.Booking}
  Equal.cong(Bool, S.Booking, b => S.repeat(True{}, b, P.Claimed{}),
    String.eq(task, task), True{}, Eq.text_refl(task))

law foreign_session:
  for +key: S.SessionKey
  for +snapshot: S.Snapshot
  for command: S.Command
  for mismatch: {S.same_key(key, S.saved_key(snapshot)) == False{} : Bool}
  {S.plan(key, snapshot, command) == S.Denied{} : S.Plan}

def foreign_session(key, snapshot, command, mismatch):
  match snapshot:
    case S.Snapshot{binding, repo, name, +state}:
      +s = {S.Snapshot{binding, repo, name, state} : S.Snapshot}
      %Equal.sym(Bool, S.same_key(key, S.saved_key(s)), False{}, mismatch) :
        {S.dispatch(_ && S.current(s), state, command) == S.Denied{} : S.Plan}
      {==}

law stale_reservation:
  for +key: S.SessionKey
  for +snapshot: S.Snapshot
  for command: S.Command
  for mismatch: {S.verified(key, snapshot) == False{} : Bool}
  {S.plan(key, snapshot, command) == S.Denied{} : S.Plan}

def stale_reservation(key, snapshot, command, mismatch):
  match snapshot:
    case S.Snapshot{binding, repo, name, +state}:
      Equal.cong(Bool, S.Plan, b => S.dispatch(b, state, command),
        S.verified(key, S.Snapshot{binding, repo, name, state}), False{}, mismatch)

# An interruption before a completion commits leaves the previous snapshot.
# For every attempted completion specify exactly which one may clear it.
def expected(binding: S.Binding, allowed: Bool, state: P.State, op: P.Operation, result: P.ResultOfSync) -> Maybe<S.Binding>:
  match allowed state op result:
    case True{} P.Held{_, P.Pending{P.Release{}}, _} P.Release{} P.Success{}:
      None{}
    case _ _ _ _:
      Some{binding}

law binding_lifetime:
  for +binding: S.Binding
  for +allowed: Bool
  for +state: P.State
  for +op: P.Operation
  for +result: P.ResultOfSync
  {S.retain(binding, allowed, state, op, result)
    == expected(binding, allowed, state, op, result) : Maybe<S.Binding>}

def binding_lifetime(binding, allowed, state, op, result):
  match allowed state op result:
    case False{} _ _ _:
      {==}
    case True{} P.Free{} _ _:
      {==}
    case True{} P.Held{_, P.Claimed{}, _} _ _:
      {==}
    case True{} P.Held{_, P.Blocked{_}, _} _ _:
      {==}
    case True{} P.Held{_, P.Pending{P.Claim{}}, _} P.Claim{} P.Success{}:
      {==}
    case True{} P.Held{_, P.Pending{P.Claim{}}, _} P.Claim{} P.Failure{}:
      {==}
    case True{} P.Held{_, P.Pending{P.Claim{}}, _} P.Release{} _:
      {==}
    case True{} P.Held{_, P.Pending{P.Release{}}, _} P.Claim{} _:
      {==}
    case True{} P.Held{_, P.Pending{P.Release{}}, _} P.Release{} P.Success{}:
      {==}
    case True{} P.Held{_, P.Pending{P.Release{}}, _} P.Release{} P.Failure{}:
      {==}

law completion:
  for +key: S.SessionKey
  for +binding: S.Binding
  for +repo: String
  for +name: String
  for +state: P.State
  for +op: P.Operation
  for +result: P.ResultOfSync
  {S.after(key, S.Snapshot{binding, repo, name, state}, op, result)
    == expected(binding, S.verified(key, S.Snapshot{binding, repo, name, state}), state, op, result) : Maybe<S.Binding>}

def completion(key, binding, repo, name, state, op, result):
  binding_lifetime(binding, S.verified(key, S.Snapshot{binding, repo, name, state}), state, op, result)

law reuse_claimed:
  for +key: S.SessionKey
  for +binding: S.Binding
  for +repo: String
  for +name: String
  for +lease: P.Lease
  for +updated: Nat
  for valid: {S.verified(key, S.Snapshot{binding, repo, name, P.Held{lease, P.Claimed{}, updated}}) == True{} : Bool}
  {S.book(key, Some{S.Snapshot{binding, repo, name, P.Held{lease, P.Claimed{}, updated}}}, repo, P.task_of(lease))
    == S.Reuse{} : S.Booking}

def reuse_claimed(key, binding, repo, name, lease, updated, valid):
  %Equal.sym(Bool, S.verified(key, S.Snapshot{binding, repo, name, P.Held{lease, P.Claimed{}, updated}}), True{}, valid) :
    {S.repeat(_, String.eq(repo, repo) && String.eq(P.task_of(lease), P.task_of(lease)), P.Claimed{})
      == S.Reuse{} : S.Booking}
  identical_booking(repo, P.task_of(lease))

law foreign_completion:
  for +key: S.SessionKey
  for +binding: S.Binding
  for +repo: String
  for +name: String
  for +state: P.State
  for op: P.Operation
  for result: P.ResultOfSync
  for mismatch: {S.same_key(key, S.saved_key(S.Snapshot{binding, repo, name, state})) == False{} : Bool}
  {S.after(key, S.Snapshot{binding, repo, name, state}, op, result) == Some{binding} : Maybe<S.Binding>}

def foreign_completion(key, binding, repo, name, state, op, result, mismatch):
  +s = {S.Snapshot{binding, repo, name, state} : S.Snapshot}
  %Equal.sym(Bool, S.same_key(key, S.saved_key(s)), False{}, mismatch) :
    {S.retain(binding, _ && S.current(s), state, op, result) == Some{binding} : Maybe<S.Binding>}
  {==}

law wrong_pool:
  for +pool: String
  for +other: String
  for name: String
  for saved: String
  for mismatch: {String.eq(pool, other) == False{} : Bool}
  {S.same_key(S.SessionKey{pool, name}, S.SessionKey{other, saved}) == False{} : Bool}

def wrong_pool(pool, other, name, saved, mismatch):
  %Equal.sym(Bool, String.eq(pool, other), False{}, mismatch) :
    {_ && String.eq(name, saved) == False{} : Bool}
  {==}

law different_name:
  for same_pool: Bool
  for +name: String
  for +saved: String
  for mismatch: {String.eq(name, saved) == False{} : Bool}
  {same_pool && String.eq(name, saved) == False{} : Bool}

def different_name(same_pool, name, saved, mismatch):
  match same_pool:
    case True{}:
      mismatch
    case False{}:
      {==}

law wrong_session_name:
  for pool: String
  for other: String
  for +name: String
  for +saved: String
  for mismatch: {String.eq(name, saved) == False{} : Bool}
  {S.same_key(S.SessionKey{pool, name}, S.SessionKey{other, saved}) == False{} : Bool}

def wrong_session_name(pool, other, name, saved, mismatch):
  different_name(String.eq(pool, other), name, saved, mismatch)
