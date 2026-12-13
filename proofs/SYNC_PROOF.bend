import Base
import ../src/domain/readiness.bend as G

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

law wrong_branch:
  for +s: G.Snapshot
  for +config: G.Config
  for clean: {G.clean(s) == G.Eligible{} : G.Check}
  for mismatch: {G.on_base(s, config) == False{} : Bool}
  {G.ready(s, config) == G.Ineligible{G.WrongBranch{}} : G.Check}

def wrong_branch(s, config, clean, mismatch):
  %Equal.sym(G.Check, G.clean(s), G.Eligible{}, clean) :
    {G.first(_, Bool.pick(G.Check, G.on_base(s, config), G.Eligible{}, G.Ineligible{G.WrongBranch{}}))
      == G.Ineligible{G.WrongBranch{}} : G.Check}
  Equal.cong(Bool, G.Check, b => Bool.pick(G.Check, b, G.Eligible{}, G.Ineligible{G.WrongBranch{}}),
    G.on_base(s, config), False{}, mismatch)

law incomplete:
  for check: G.Check
  for +head: String
  for ready: {check == G.Eligible{} : G.Check}
  {G.Outcome{G.first(check, G.Ineligible{G.SyncIncomplete{}}), head}
    == G.Outcome{G.Ineligible{G.SyncIncomplete{}}, head} : G.Outcome}

def incomplete(check, head, ready):
  Equal.cong(G.Check, G.Outcome, reason => G.Outcome{G.first(reason, G.Ineligible{G.SyncIncomplete{}}), head},
  check, G.Eligible{}, ready)

law reject_base:
  for check: G.Check
  for +head: String
  for h: Bool
  for other: Bool
  for a: Bool
  for b: Bool
  for ready: {check == G.Eligible{} : G.Check}
  {G.Outcome{G.first(check, Bool.pick(G.Check, h && False{} && other && a && b, G.Eligible{}, G.Ineligible{G.SyncIncomplete{}})), head}
    == G.Outcome{G.Ineligible{G.SyncIncomplete{}}, head} : G.Outcome}

def reject_base(check, head, h, other, a, b, ready):
  match h:
    case True{}:
      incomplete(check, head, ready)
    case False{}:
      incomplete(check, head, ready)

law wrong_base:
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
  for mismatch: {String.eq(base, expected) == False{} : Bool}
  for ready: {G.ready(G.Snapshot{G.Info{branch, local_issue, head, base},
    G.Tracking{tracking_issue, ref, tip, ahead, behind}}, cfg) == G.Eligible{} : G.Check}
  {G.verify(G.Snapshot{G.Info{branch, local_issue, head, base},
    G.Tracking{tracking_issue, ref, tip, ahead, behind}}, cfg, expected)
    == G.Outcome{G.Ineligible{G.SyncIncomplete{}}, head} : G.Outcome}

def wrong_base(branch, local_issue, tracking_issue, ref, head, base, tip, ahead, behind, cfg, expected, mismatch, ready):
  +s : G.Snapshot = G.Snapshot{G.Info{branch, local_issue, head, base}, G.Tracking{tracking_issue, ref, tip, ahead, behind}}
  %Equal.sym(Bool, String.eq(base, expected), False{}, mismatch) :
    {G.Outcome{G.first(G.ready(s, cfg), Bool.pick(G.Check,
      String.eq(head, expected) && _ && String.eq(tip, expected)
      && String.eq(ahead, "0") && String.eq(behind, "0"), G.Eligible{}, G.Ineligible{G.SyncIncomplete{}})), head}
      == G.Outcome{G.Ineligible{G.SyncIncomplete{}}, head} : G.Outcome}
  reject_base(G.ready(s, cfg), head, String.eq(head, expected), String.eq(tip, expected),
    String.eq(ahead, "0"), String.eq(behind, "0"), ready)

law reject_tip:
  for check: G.Check
  for +head: String
  for h: Bool
  for other: Bool
  for a: Bool
  for b: Bool
  for ready: {check == G.Eligible{} : G.Check}
  {G.Outcome{G.first(check, Bool.pick(G.Check, h && other && False{} && a && b, G.Eligible{}, G.Ineligible{G.SyncIncomplete{}})), head}
    == G.Outcome{G.Ineligible{G.SyncIncomplete{}}, head} : G.Outcome}

def reject_tip(check, head, h, other, a, b, ready):
  match h other:
    case True{} True{}:
      incomplete(check, head, ready)
    case True{} False{}:
      incomplete(check, head, ready)
    case False{} _:
      incomplete(check, head, ready)

law wrong_tip:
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
  for mismatch: {String.eq(tip, expected) == False{} : Bool}
  for ready: {G.ready(G.Snapshot{G.Info{branch, local_issue, head, base},
    G.Tracking{tracking_issue, ref, tip, ahead, behind}}, cfg) == G.Eligible{} : G.Check}
  {G.verify(G.Snapshot{G.Info{branch, local_issue, head, base},
    G.Tracking{tracking_issue, ref, tip, ahead, behind}}, cfg, expected)
    == G.Outcome{G.Ineligible{G.SyncIncomplete{}}, head} : G.Outcome}

def wrong_tip(branch, local_issue, tracking_issue, ref, head, base, tip, ahead, behind, cfg, expected, mismatch, ready):
  +s : G.Snapshot = G.Snapshot{G.Info{branch, local_issue, head, base}, G.Tracking{tracking_issue, ref, tip, ahead, behind}}
  %Equal.sym(Bool, String.eq(tip, expected), False{}, mismatch) :
    {G.Outcome{G.first(G.ready(s, cfg), Bool.pick(G.Check,
      String.eq(head, expected) && String.eq(base, expected) && _
      && String.eq(ahead, "0") && String.eq(behind, "0"), G.Eligible{}, G.Ineligible{G.SyncIncomplete{}})), head}
      == G.Outcome{G.Ineligible{G.SyncIncomplete{}}, head} : G.Outcome}
  reject_tip(G.ready(s, cfg), head, String.eq(head, expected), String.eq(base, expected),
    String.eq(ahead, "0"), String.eq(behind, "0"), ready)
