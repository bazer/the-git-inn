import Base
import ./common.bend as C
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../storage/schema.bend as Schema
import ../terminal/display.bend as F

# Quote the path as one POSIX shell word. Use a longer Markdown delimiter
# than any run of backticks in the path so it remains one code span.
def guide(+root: String, repo: String) -> String:
  quoted = "'" ++ String.join(String.split(root, '\u{27}'), "'\\''") ++ "'"
  +ticks = String.repeat("`", List.length(&2, String, String.split(root, '`')))
  +prefix = ticks ++ "git inn --pool " ++ quoted ++ " "
  "# Working with The Git Inn\n"
  ++ "1. Use one stable, unique session per worker across shells. Precedence is `--session NAME`, then `CODEX_THREAD_ID`, then `GIT_INN_SESSION`.\n"
  ++ "2. Book a room before editing or building. Run " ++ prefix ++ "book \"Describe the task\" --repo " ++ repo ++ ticks ++ " and confirm `claimed`.\n"
  ++ "3. Verify your booking with " ++ prefix ++ "room" ++ ticks ++ ". Work on a task branch in the directory it prints. A stale booking remains occupied.\n"
  ++ "4. Run " ++ prefix ++ "resume" ++ ticks ++ " in a fresh shell and periodically to refresh the heartbeat.\n"
  ++ "5. To return a room, save your work, check Git status, run " ++ prefix ++ "leave" ++ ticks ++ " and confirm `free`.\n"
  ++ "6. If booking or return is blocked or interrupted, confirm the previous command and its Git processes have stopped. Fix the cause and run "
  ++ prefix ++ "retry" ++ ticks ++ " with the same session."

def run(+db: U32, selection: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +repo : String <- R.auto_repo(db, selection)
    C.name(repo)
    R.repo_exists(db, repo)
    +root : String <- D.scalar(db, "SELECT root FROM settings", [])
    C.usage(String.eq(F.safe(root), root), "Cannot print a pool path with control characters.")
    Schema.ensure(db)
    return guide(root, repo)
