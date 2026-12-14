import Base
import 0x8d5f1a30a3a3ca63c64b43b43f3bed41/os.bend as TtyOs
import ./common.bend as C
import ../storage/db.bend as D
import ../terminal/display.bend as F
import ./views.bend as V

# Only public failure codes select advice. Never echo a remote, a command's
# stderr, the caller's arguments or the contents of a session record.
def cause(reason: String) -> String:
  match reason:
    case "dirty_checkout":
      "Save your changes on a task branch and check git status."
    case "fetch_failed":
      "Check remote access and network availability."
    case "base_ahead":
      "Preserve unpublished base commits on a branch and reconcile the base with its upstream."
    case "remote_changed":
      "Verify the configured remote against the registered repository."
    case "upstream_invalid":
      "Check the base branch and its configured upstream."
    case "git_in_progress":
      "Finish the current Git operation first."
    case "wrong_branch":
      "Check the working tree and return to the base branch when safe."
    case "switch_failed":
      "Check for conflicting files, including ignored files. Save them before switching branches."
    case "fast_forward_failed":
      "Check for diverged commits and conflicting files. Preserve local work."
    case _:
      "Inspect git inn status --details and resolve the reported problem."

def advice(code: String, reason: String, session: Bool) -> String:
  match code:
    case "busy":
      "Wait for the current operation to stop. Inspect git inn status before continuing."
    case "not_owner":
      "Check the original owner and session. Leave another session's reservation intact."
    case "reserved":
      "Choose another room or wait for the owner to return this one."
    case "unavailable":
      "Verify the checkout path and pool binding with git inn doctor. Preserve the marker."
    case "cannot_resume":
      "Check the saved task and operation with git inn status --details."
    case "session_pending":
      "Inspect git inn status --details. Confirm the previous operation stopped and resolve the cause before git inn retry."
    case "not_ready":
      cause(reason)
    case "claim_blocked":
      cause(reason) ++ " Confirm the previous Git process has stopped. " ++
        Bool.pick(String, session, "Run git inn retry.", "Use git inn recover with --action claim and the original credentials.")
    case "release_blocked":
      cause(reason) ++ " Confirm the previous Git process has stopped. " ++
        Bool.pick(String, session, "Run git inn retry.", "Use git inn recover with --action release and the original credentials.")
    case _:
      ""

# Keep names bounded and terminal-safe. Suppress the whole list if a path
# resembles a URL or contains the private credential of the current lease.
def changes(+db: U32, name: String, path: String, needed: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +files : String <- V.changed_files(path, needed)
    D.scalar(db, "SELECT CASE WHEN instr(?2,'://') OR instr(?2,'@') OR EXISTS("
      ++ "SELECT 1 FROM leases WHERE checkout=?1 AND instr(?2,token)) THEN '' ELSE substr(?2,1,512) END",
      [name, F.safe(files)])

def describe(+db: U32, +name: String, path: String, session: Bool, +message: String, fields: List<String>) -> C.TaskIO(String):
  match fields:
    case +code <> +reason <> Nil{}:
      do C.TaskIO<String>:
        +hint : String = advice(code, reason, session)
        # A blocked return is already committed. Do not start a Git process
        # on a rejected preflight inside the pool writer transaction.
        files : String <- changes(db, name, path, String.eq(code, "release_blocked") && String.eq(reason, "dirty_checkout"))
        D.scalar(db, "SELECT CASE WHEN ?3='' THEN ?1 ELSE json_set(?1,"
          ++ "'$.error.message',?2||': '||(?1->>'$.error.message')||' '||?3,"
          ++ "'$.error.details.checkout',?2,'$.error.details.next',?3,"
          ++ "'$.error.details.reservation_active',json(CASE WHEN EXISTS(SELECT 1 FROM leases WHERE checkout=?2) THEN 'true' ELSE 'false' END),"
          ++ "'$.error.details.changes',nullif(?4,'')) END", [message, F.safe(name), hint, files])
    case _:
      C.TaskIO.pure(String, message)

def detail(+db: U32, name: String, path: String, session: Bool, +message: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    fields : List<String> <- D.row(db, "SELECT ?1->>'$.error.code',coalesce(?1->>'$.error.details.reason','')", [message], 2n)
    describe(db, name, path, session, message, fields)

def prefer(original: String, result: Result<&1, &1, C.Problem, String>) -> String:
  match result:
    case Done{out}:
      out
    case Fail{_}:
      original

def explain(-A: Type, db: U32, name: String, path: String, session: Bool, result: Result<&1, &1, C.Problem, A>) -> C.TaskIO(A):
  match result:
    case Fail{C.Diagnostic{status, +message}}:
      do C.TaskIO<A>:
        decorated : Result<&1, &1, C.Problem, String> <- C.lift(Result<&1, &1, C.Problem, String>, detail(db, name, path, session, message))
        C.abort(A, status, prefer(message, decorated))
    case other:
      IO.pure(Result<&1, &1, C.Problem, A>, other)

def guard(-A: Type, db: U32, name: String, path: String, session: Bool, action: C.TaskIO(A)) -> C.TaskIO(A):
  IO.bind(Result<&1, &1, C.Problem, A>, Result<&1, &1, C.Problem, A>, action, explain(A, db, name, path, session))

# Keep explicit JSON and redirected output stable. Interactive session
# failures show a short, sanitized message on the original error stream.
def interactive(words: +List<String>, json: Bool) -> C.TaskIO(Bool):
  match words json:
    case command <> _ False{}:
      Bool.pick(C.TaskIO(Bool), C.contains(["book", "resume", "leave", "retry"], command),
        C.lift(Bool, TtyOs.stdout_tty()), C.TaskIO.pure(Bool, False{}))
    case _ _:
      C.TaskIO.pure(Bool, False{})

def failure_hint() -> String:
  "Session command failed. Inspect git inn status --details before retrying."

def text(db: U32, message: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    line : String <- D.scalar(db, "SELECT (?1->>'$.error.message')||coalesce(' Changes: '||(?1->>'$.error.details.changes'),'')", [message])
    return F.safe(C.nonempty(line, failure_hint()))

# Use only the committed response for the outcome, including retries. Keep
# the whole path on its own line so the terminal can wrap it without clipping.
def summary(fields: List<String>) -> String:
  match fields:
    case room <> "free" <> _ <> _ <> Nil{}:
      "Returned " ++ F.safe(room) ++ " (free)"
    case room <> state <> +path <> +branch <> Nil{}:
      +clean = F.safe(path)
      location = Bool.pick(String, String.eq(clean, path), clean, "Path contains controls. Use --json for the exact path.")
      action = Bool.pick(String, String.is_empty(branch), "Booked ", "Resumed ")
      ref = Bool.pick(String, String.is_empty(branch), "", "\nBranch: " ++ F.safe(branch))
      action ++ F.safe(room) ++ " (" ++ F.safe(state) ++ ")" ++ ref ++ "\n" ++ location
    case _:
      "Operation completed. Check git inn status."

def success(db: U32, message: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    fields : List<String> <- D.row(db, "SELECT ?1->>'checkout',coalesce(?1->>'status',?1->>'state'),?1->>'path',"
      ++ "CASE WHEN json_type(?1,'$.branch') IS NULL THEN '' WHEN json_type(?1,'$.branch')='null' THEN 'detached HEAD' "
      ++ "WHEN NOT EXISTS(SELECT 1 FROM leases WHERE checkout=(?1->>'checkout') "
      ++ "AND reservation_id=(?1->>'reservation_id') AND instr(?1->>'branch',token)=0) "
      ++ "THEN '[private]' ELSE ?1->>'branch' END", [message], 4n)
    return summary(fields)

def render(db: U32, enabled: Bool, result: Result<&1, &1, C.Problem, String>) -> C.TaskIO(String):
  match enabled result:
    case True{} Done{message}:
      do C.TaskIO<String>:
        line : Result<&1, &1, C.Problem, String> <- C.lift(Result<&1, &1, C.Problem, String>, success(db, message))
        return prefer("Operation completed. Check git inn status.", line)
    case True{} Fail{C.Diagnostic{status, message}}:
      do C.TaskIO<String>:
        line : Result<&1, &1, C.Problem, String> <- C.lift(Result<&1, &1, C.Problem, String>, text(db, message))
        C.abort(String, status, prefer(failure_hint(), line))
    case _ other:
      IO.pure(Result<&1, &1, C.Problem, String>, other)

def display(db: U32, words: +List<String>, json: Bool, action: C.TaskIO(String)) -> C.TaskIO(String):
  do C.TaskIO<String>:
    enabled : Bool <- interactive(words, json)
    result : Result<&1, &1, C.Problem, String> <- C.lift(Result<&1, &1, C.Problem, String>, action)
    render(db, enabled, result)
