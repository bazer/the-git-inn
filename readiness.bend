import Base

# Only this boundary translates a check to a public or stored error code.
type Reason is Data:
  GitInProgress{}
  DetachedHead{}
  MissingCommit{}
  DirtyCheckout{}
  GitFailed{}
  UpstreamInvalid{}
  BaseAhead{}
  RemoteChanged{}
  WrongBranch{}
  SyncIncomplete{}
  FastForwardFailed{}
  FetchFailed{}
  SwitchFailed{}
  Unavailable{}
  BindingIncomplete{}
  BindingChanged{}
  Busy{}

type Check is Data:
  Eligible{}
  Ineligible{reason: Reason}

def reason_code(reason: Reason) -> String:
  match reason:
    case GitInProgress{}:
      "git_in_progress"
    case DetachedHead{}:
      "detached_head"
    case MissingCommit{}:
      "missing_commit"
    case DirtyCheckout{}:
      "dirty_checkout"
    case GitFailed{}:
      "git_failed"
    case UpstreamInvalid{}:
      "upstream_invalid"
    case BaseAhead{}:
      "base_ahead"
    case RemoteChanged{}:
      "remote_changed"
    case WrongBranch{}:
      "wrong_branch"
    case SyncIncomplete{}:
      "sync_incomplete"
    case FastForwardFailed{}:
      "fast_forward_failed"
    case FetchFailed{}:
      "fetch_failed"
    case SwitchFailed{}:
      "switch_failed"
    case Unavailable{}:
      "unavailable"
    case BindingIncomplete{}:
      "binding_incomplete"
    case BindingChanged{}:
      "binding_changed"
    case Busy{}:
      "busy"

def code(result: Check) -> String:
  match result:
    case Eligible{}:
      ""
    case Ineligible{reason}:
      reason_code(reason)

def ok(result: Check) -> Bool:
  match result:
    case Eligible{}:
      True{}
    case Ineligible{_}:
      False{}

def first(primary: Check, fallback: Check) -> Check:
  match primary:
    case Eligible{}:
      fallback
    case Ineligible{reason}:
      Ineligible{reason}

def dirty(check: Check) -> Bool:
  match check:
    case Ineligible{DirtyCheckout{}}:
      True{}
    case _:
      False{}

type Info is Data:
  Info{branch: String, issue: Check, head: String, base_head: String}

type Config is Data:
  Config{base: String, remote: String, identity: String}

type Tracking is Data:
  Tracking{problem: Check, upstream: String, tip: String, ahead: String, behind: String}

type Snapshot is Data:
  Snapshot{git: Info, tracking: Tracking}

type Outcome is Data:
  Outcome{check: Check, head: String}

def on_base(s: Snapshot, config: Config) -> Bool:
  Snapshot{Info{branch, _, _, _}, _} = s
  Config{base, _, _} = config
  String.eq(branch, base)

def clean(s: Snapshot) -> Check:
  Snapshot{Info{_, issue, _, _}, Tracking{tracking, _, _, _, _}} = s
  first(issue, tracking)

def ready(+s: Snapshot, config: Config) -> Check:
  first(clean(s), Bool.pick(Check, on_base(s, config), Eligible{}, Ineligible{WrongBranch{}}))

def verify(+s: Snapshot, config: Config, +expected: String) -> Outcome:
  Snapshot{Info{_, _, +head, base}, Tracking{_, _, tip, ahead, behind}} = s
  same = String.eq(head, expected) && String.eq(base, expected) && String.eq(tip, expected)
    && String.eq(ahead, "0") && String.eq(behind, "0")
  issue = first(ready(s, config), Bool.pick(Check, same, Eligible{}, Ineligible{SyncIncomplete{}}))
  Outcome{issue, head}
