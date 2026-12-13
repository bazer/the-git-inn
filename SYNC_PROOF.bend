import Base
import ./readiness.bend as G

# Given a snapshot, neither a branch match nor successful tracking checks
# can suppress a local problem.
law local_problem:
  for branch: String
  for reason: G.Reason
  for head: String
  for base: String
  for tracking: G.Tracking
  for cfg: G.Config
  {G.ready(G.Snapshot{G.Info{branch, G.Ineligible{reason}, head, base}, tracking}, cfg)
    == G.Ineligible{reason} : G.Check}

def local_problem(branch, reason, head, base, tracking, cfg):
  match tracking:
    case G.Tracking{_, _, _, _, _}:
      {==}

# This includes a remote mismatch, invalid upstream and unpublished commits.
law tracking_problem:
  for branch: String
  for head: String
  for base: String
  for reason: G.Reason
  for ref: String
  for tip: String
  for ahead: String
  for behind: String
  for cfg: G.Config
  {G.ready(G.Snapshot{G.Info{branch, G.Eligible{}, head, base},
    G.Tracking{G.Ineligible{reason}, ref, tip, ahead, behind}}, cfg) == G.Ineligible{reason} : G.Check}

def tracking_problem(branch, head, base, reason, ref, tip, ahead, behind, cfg):
  {==}

# Even when other checks pass, a different HEAD cannot verify the fetch.
law wrong_revision:
  for +branch: String
  for +local_issue: G.Check
  for +tracking_issue: G.Check
  for +ref: String
  for +head: String
  for +base: String
  for +tip: String
  for +ahead: String
  for +behind: String
  for +cfg: G.Config
  for +expected: String
  for mismatch: {String.eq(head, expected) == False{} : Bool}
  for ready: {G.ready(G.Snapshot{G.Info{branch, local_issue, head, base},
    G.Tracking{tracking_issue, ref, tip, ahead, behind}}, cfg) == G.Eligible{} : G.Check}
  {G.verify(G.Snapshot{G.Info{branch, local_issue, head, base},
    G.Tracking{tracking_issue, ref, tip, ahead, behind}}, cfg, expected)
    == G.Outcome{G.Ineligible{G.SyncIncomplete{}}, head} : G.Outcome}

def wrong_revision(branch, local_issue, tracking_issue, ref, head, base, tip, ahead, behind, cfg, expected, mismatch, ready):
  +s : G.Snapshot = G.Snapshot{G.Info{branch, local_issue, head, base}, G.Tracking{tracking_issue, ref, tip, ahead, behind}}
  %Equal.sym(Bool, String.eq(head, expected), False{}, mismatch) :
    {G.Outcome{G.first(G.ready(s, cfg), Bool.pick(G.Check,
      _ && String.eq(base, expected) && String.eq(tip, expected)
      && String.eq(ahead, "0") && String.eq(behind, "0"), G.Eligible{}, G.Ineligible{G.SyncIncomplete{}})), head}
      == G.Outcome{G.Ineligible{G.SyncIncomplete{}}, head} : G.Outcome}
  Equal.cong(G.Check, G.Outcome, reason => G.Outcome{G.first(reason, G.Ineligible{G.SyncIncomplete{}}), head},
    G.ready(s, cfg), G.Eligible{}, ready)
