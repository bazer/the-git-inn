import Base
import ./common.bend as C
import ./local.bend as Git
import ./remote.bend as Remote
import ./sync.bend as Sync

# Given a snapshot, neither a branch match nor successful tracking checks
# can suppress a local problem. Any nonempty string has the form SCon{c,t}.
law local_problem:
  for branch: String
  for +c: Char
  for +t: String
  for head: String
  for base: String
  for tracking: Remote.Tracking
  for cfg: Remote.Config
  {Sync.ready(Sync.Snapshot{Git.Info{branch, SCon{c, t}, head, base}, tracking}, cfg)
    == SCon{c, t} : String}

def local_problem(branch, c, t, head, base, tracking, cfg):
  match tracking:
    case Remote.Tracking{_, _, _, _, _}:
      {==}

# This includes a remote mismatch, invalid upstream and unpublished commits.
law tracking_problem:
  for branch: String
  for head: String
  for base: String
  for +c: Char
  for +t: String
  for ref: String
  for tip: String
  for ahead: String
  for behind: String
  for cfg: Remote.Config
  {Sync.ready(Sync.Snapshot{Git.Info{branch, "", head, base},
    Remote.Tracking{SCon{c, t}, ref, tip, ahead, behind}}, cfg) == SCon{c, t} : String}

def tracking_problem(branch, head, base, c, t, ref, tip, ahead, behind, cfg):
  {==}

# Even when other checks pass, a different HEAD cannot verify the fetch.
law wrong_revision:
  for +branch: String
  for +local_issue: String
  for +tracking_issue: String
  for +ref: String
  for +head: String
  for +base: String
  for +tip: String
  for +ahead: String
  for +behind: String
  for +cfg: Remote.Config
  for +expected: String
  for mismatch: {String.eq(head, expected) == False{} : Bool}
  for ready: {Sync.ready(Sync.Snapshot{Git.Info{branch, local_issue, head, base},
    Remote.Tracking{tracking_issue, ref, tip, ahead, behind}}, cfg) == "" : String}
  {Sync.verify(Sync.Snapshot{Git.Info{branch, local_issue, head, base},
    Remote.Tracking{tracking_issue, ref, tip, ahead, behind}}, cfg, expected)
    == Sync.Outcome{"sync_incomplete", head} : Sync.Outcome}

def wrong_revision(branch, local_issue, tracking_issue, ref, head, base, tip, ahead, behind, cfg, expected, mismatch, ready):
  +s : Sync.Snapshot = Sync.Snapshot{Git.Info{branch, local_issue, head, base}, Remote.Tracking{tracking_issue, ref, tip, ahead, behind}}
  %Equal.sym(Bool, String.eq(head, expected), False{}, mismatch) :
    {Sync.Outcome{C.nonempty(Sync.ready(s, cfg), Bool.pick(String,
      _ && String.eq(base, expected) && String.eq(tip, expected)
      && String.eq(ahead, "0") && String.eq(behind, "0"), "", "sync_incomplete")), head}
      == Sync.Outcome{"sync_incomplete", head} : Sync.Outcome}
  Equal.cong(String, Sync.Outcome, reason => Sync.Outcome{C.nonempty(reason, "sync_incomplete"), head},
    Sync.ready(s, cfg), "", ready)
