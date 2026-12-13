import Base
import ./pool.bend as P

# Inputs are validated by the caller. The key excludes repository and task.
type SessionKey is Data:
  SessionKey{pool: String, session: String}

type Binding is Data:
  Binding{key: SessionKey, repo: String, checkout: String, id: String, credentials: P.Credentials}

# Pair the saved binding with the current registry and lease under lock.
type Snapshot is Data:
  Snapshot{binding: Binding, repo: String, checkout: String, state: P.State}

def same_key(left: SessionKey, right: SessionKey) -> Bool:
  SessionKey{root, name} = left
  SessionKey{pool, session} = right
  String.eq(root, pool) && String.eq(name, session)

def saved_key(snapshot: Snapshot) -> SessionKey:
  Snapshot{Binding{key, _, _, _, _}, _, _, _} = snapshot
  key

def current(snapshot: Snapshot) -> Bool:
  Snapshot{Binding{_, repo, room, id, key}, actual, name, state} = snapshot
  match state:
    case P.Free{}:
      False{}
    case P.Held{P.Lease{live, credentials, _, _}, _, _}:
      String.eq(repo, actual) && String.eq(room, name) && String.eq(id, live) && P.matches(credentials, key)

def verified(key: SessionKey, +snapshot: Snapshot) -> Bool:
  same_key(key, saved_key(snapshot)) && current(snapshot)

type Booking is Data:
  Search{}
  Reuse{}
  Conflict{}
  Interrupted{op: P.Operation}
  Stale{}

def repeat(allowed: Bool, identical: Bool, phase: P.Phase) -> Booking:
  match allowed identical phase:
    case False{} _ _:
      Stale{}
    case True{} False{} _:
      Conflict{}
    case True{} True{} P.Claimed{}:
      Reuse{}
    case True{} True{} P.Pending{op}:
      Interrupted{op}
    case True{} True{} P.Blocked{op}:
      Interrupted{op}

# Only a confirmed absence permits candidate selection.
def book(key: SessionKey, saved: Maybe<Snapshot>, repo: String, task: String) -> Booking:
  match saved:
    case None{}:
      Search{}
    case Some{+snapshot}:
      Snapshot{_, actual, _, state} = snapshot
      match state:
        case P.Free{}:
          Stale{}
        case P.Held{lease, phase, _}:
          repeat(verified(key, snapshot), String.eq(actual, repo) && String.eq(P.task_of(lease), task), phase)

type Command is Data:
  Resume{}
  LeaveRoom{}
  Retry{}

type Plan is Data:
  Denied{}
  Refresh{}
  Return{}
  Recover{op: P.Operation}
  NeedsRetry{op: P.Operation}
  NothingPending{}

def interrupted(command: Command, op: P.Operation) -> Plan:
  match command:
    case Retry{}:
      Recover{op}
    case _:
      NeedsRetry{op}

def dispatch(allowed: Bool, state: P.State, command: Command) -> Plan:
  match allowed state:
    case False{} _:
      Denied{}
    case True{} P.Free{}:
      Denied{}
    case True{} P.Held{_, phase, _}:
      match phase command:
        case P.Claimed{} Resume{}:
          Refresh{}
        case P.Claimed{} LeaveRoom{}:
          Return{}
        case P.Claimed{} Retry{}:
          NothingPending{}
        case P.Pending{op} request:
          interrupted(request, op)
        case P.Blocked{op} request:
          interrupted(request, op)

def plan(key: SessionKey, +snapshot: Snapshot, command: Command) -> Plan:
  Snapshot{_, _, _, state} = snapshot
  dispatch(verified(key, snapshot), state, command)

# Compute the binding to persist alongside the lease and event in the same commit.
def commit_binding(binding: Binding, decision: P.Decision) -> Maybe<Binding>:
  match decision:
    case P.Applied{P.Free{}, P.Released{}}:
      None{}
    case _:
      Some{binding}

def retain(binding: Binding, allowed: Bool, state: P.State, op: P.Operation, result: P.ResultOfSync) -> Maybe<Binding>:
  match allowed state:
    case True{} P.Held{lease, phase, updated}:
      commit_binding(binding, P.finish(lease, updated, phase, op, result))
    case _ _:
      Some{binding}

def after(key: SessionKey, +snapshot: Snapshot, op: P.Operation, result: P.ResultOfSync) -> Maybe<Binding>:
  Snapshot{binding, _, _, state} = snapshot
  retain(binding, verified(key, snapshot), state, op, result)
