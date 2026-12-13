import Base

# One checkout. The caller supplies fresh ids, tokens and timestamps.
type Credentials is Data:
  Credentials{owner: String, token: String}

type Lease is Data:
  Lease{id: String, key: Credentials, task: String, started: Nat}

type Operation is Data:
  Claim{}
  Release{}

type Phase is Data:
  Pending{op: Operation}
  Claimed{}
  Blocked{op: Operation}

type State is Data:
  Free{}
  Held{lease: Lease, phase: Phase, updated: Nat}

type LeaseEvent is Data:
  ClaimStarted{}
  ClaimResumed{}
  ClaimFinished{}
  HeartbeatRecorded{}
  ReleaseStarted{}
  Released{}
  Failed{op: Operation}

type Reason is Data:
  InvalidLease{}
  Reserved{}
  NotReady{}
  NotOwner{}
  CannotResume{}
  UnexpectedResult{}

# A rejection has neither a replacement state nor a history entry.
type Decision is Data:
  Applied{state: State, event: LeaseEvent}
  Rejected{reason: Reason}

def event(decision: Decision) -> Maybe<LeaseEvent>:
  match decision:
    case Applied{_, entry}:
      Some{entry}
    case Rejected{_}:
      None{}

def next(before: State, decision: Decision) -> State:
  match decision:
    case Applied{state, _}:
      state
    case Rejected{_}:
      before

# Age is a display hint. Neither claim nor act consults it.
def stale(state: State, now: Nat, threshold: Nat) -> Bool:
  match state:
    case Free{}:
      False{}
    case Held{_, _, updated}:
      Nat.is_gt(Nat.sub(now, updated), threshold)

def present(value: String) -> Bool:
  Bool.not(String.is_empty(String.trim(value)))

def valid(lease: Lease) -> Bool:
  Lease{id, Credentials{owner, token}, task, _} = lease
  present(id) && present(owner) && present(token) && present(task)

def started_at(lease: Lease) -> Nat:
  Lease{_, _, _, at} = lease
  at

def start(+lease: Lease, ready: Bool, valid_lease: Bool) -> Decision:
  match ready valid_lease:
    case _ False{}:
      Rejected{InvalidLease{}}
    case False{} True{}:
      Rejected{NotReady{}}
    case True{} True{}:
      Applied{Held{lease, Pending{Claim{}}, started_at(lease)}, ClaimStarted{}}

def claim(state: State, +lease: Lease, ready: Bool) -> Decision:
  match state:
    case Held{_, _, _}:
      Rejected{Reserved{}}
    case Free{}:
      start(lease, ready, valid(lease))

def key_of(lease: Lease) -> Credentials:
  Lease{_, key, _, _} = lease
  key

def owner(key: Credentials) -> String:
  Credentials{name, _} = key
  name

def token(key: Credentials) -> String:
  Credentials{_, value} = key
  value

def matches(+stored: Credentials, +given: Credentials) -> Bool:
  String.eq(owner(stored), owner(given)) && String.eq(token(stored), token(given))

def task_of(lease: Lease) -> String:
  Lease{_, _, task, _} = lease
  task

def resumable(phase: Phase) -> Bool:
  match phase:
    case Pending{Claim{}}:
      True{}
    case Blocked{Claim{}}:
      True{}
    case _:
      False{}

def resume(lease: Lease, now: Nat, allowed: Bool, ready: Bool) -> Decision:
  match allowed ready:
    case False{} _:
      Rejected{CannotResume{}}
    case True{} False{}:
      Rejected{NotReady{}}
    case True{} True{}:
      Applied{Held{lease, Pending{Claim{}}, now}, ClaimResumed{}}

type ResultOfSync is Data:
  Success{}
  Failure{}

# An internal result may only complete the matching in-flight operation.
def finish(lease: Lease, now: Nat, phase: Phase, op: Operation, result: ResultOfSync) -> Decision:
  match phase op result:
    case Pending{Claim{}} Claim{} Success{}:
      Applied{Held{lease, Claimed{}, now}, ClaimFinished{}}
    case Pending{Release{}} Release{} Success{}:
      Applied{Free{}, Released{}}
    case Pending{Claim{}} Claim{} Failure{}:
      Applied{Held{lease, Blocked{Claim{}}, now}, Failed{Claim{}}}
    case Pending{Release{}} Release{} Failure{}:
      Applied{Held{lease, Blocked{Release{}}, now}, Failed{Release{}}}
    case _ _ _:
      Rejected{UnexpectedResult{}}

type Action is Data:
  Heartbeat{}
  Resume{task: String, ready: Bool}
  BeginRelease{}
  Finish{op: Operation, result: ResultOfSync}

def authorized(+lease: Lease, phase: Phase, action: Action, now: Nat) -> Decision:
  match action:
    case Heartbeat{}:
      Applied{Held{lease, phase, now}, HeartbeatRecorded{}}
    case Resume{task, ready}:
      resume(lease, now, resumable(phase) && String.eq(task_of(lease), task), ready)
    case BeginRelease{}:
      Applied{Held{lease, Pending{Release{}}, now}, ReleaseStarted{}}
    case Finish{op, result}:
      finish(lease, now, phase, op, result)

def check(allowed: Bool, lease: Lease, phase: Phase, action: Action, now: Nat) -> Decision:
  match allowed:
    case False{}:
      Rejected{NotOwner{}}
    case True{}:
      authorized(lease, phase, action, now)

# Entry point for all operations on an existing lease, including recovery.
def act(state: State, key: Credentials, action: Action, now: Nat) -> Decision:
  match state:
    case Free{}:
      Rejected{NotOwner{}}
    case Held{+lease, phase, _}:
      check(matches(key_of(lease), key), lease, phase, action, now)

# Candidates have already been filtered by repository and put in preference
# order. Only pre-reservation rejections may advance the search.
type Candidate is Data:
  Candidate{name: String, state: State, ready: Bool}

type Selection is Data:
  NoCheckout{}
  Stopped{reason: Reason}
  Selected{name: String, state: State, event: LeaseEvent}

# Only an unavailable candidate permits a search to continue. Once the
# decision is applied, later candidates must never see the request.
def skip(decision: Decision) -> Bool:
  match decision:
    case Rejected{Reserved{}}:
      True{}
    case Rejected{NotReady{}}:
      True{}
    case _:
      False{}

def choose(advance: Bool, name: String, decision: Decision, rest: Unit -> Selection) -> Selection:
  match advance decision:
    case True{} _:
      rest(Unit{})
    case False{} Rejected{reason}:
      Stopped{reason}
    case False{} Applied{state, event}:
      Selected{name, state, event}

def select(name: String, +decision: Decision, rest: Unit -> Selection) -> Selection:
  choose(skip(decision), name, decision, rest)

def auto(xs: List<Candidate>, +lease: Lease) -> Selection:
  match xs:
    case Nil{}:
      NoCheckout{}
    case Con{Candidate{name, state, ready}, rest}:
      select(name, claim(state, lease, ready), _ => auto(rest, lease))
