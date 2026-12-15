import Base
import ../application/common.bend as C

# Help, argument validation and the offline shell vocabulary share these
# definitions. Only fixed strings from this file are used in suggestions.
type Entry is Data:
  Entry{name: String, args: String, purpose: String, example: String, options: +List<String>}

def flags() -> +List<String>:
  ["--json", "--path", "--help", "-h", "--version", "--details", "--include-heartbeats",
   "--watch", "--table", "--fast", "--sandbox", "--probe-remote", "--dry-run", "--apply", "--legacy-stopped"]

def values() -> +List<String>:
  ["--source", "--pool", "--name", "--base-branch", "--remote", "--sync", "--repo", "--owner",
   "--session", "--limit", "--stale-minutes", "--before", "--root", "--interval", "--width", "--color", "--time-zone"]

def entries() -> +List<Entry>:
  +personal : +List<String> = ["--session", "--json"]
  +view : +List<String> = ["--repo", "--details", "--table", "--json", "--watch", "--interval", "--width", "--color"]
  +repo : +List<String> = ["--repo", "--base-branch", "--remote", "--sync", "--json"]
  [Entry{"book", "TASK", "Book a clean room", "book \"Fix login\"\n  git inn book \"Fix login\" --repo api", "--repo" <> personal},
   Entry{"room", "", "Show your current room", "room --path", "--path" <> personal},
   Entry{"resume", "", "Resume work and refresh your booking", "resume", personal},
   Entry{"leave", "", "Return your room", "leave", personal},
   Entry{"retry", "", "Complete an interrupted booking or return", "retry", personal},
   Entry{"status", "[ROOM]", "Show room availability and current bookings", "status repo-0", "--fast" <> "--stale-minutes" <> view},
   Entry{"history", "[ROOM]", "Show recent activity", "history --limit 10", "--owner" <> "--limit" <> "--before" <> "--include-heartbeats" <> view},
   Entry{"doctor", "", "Check pool health", "doctor --sandbox", ["--sandbox", "--session", "--probe-remote", "--json"]},
   Entry{"pool", "", "View and configure the pool", "pool", ["--json"]},
   Entry{"pool create", "SOURCE [N]", "Create one room or N rooms in total", "pool create https://github.com/bazer/the-git-inn.git 4", "--name" <> "--time-zone" <> repo},
   Entry{"pool expand", "to N", "Grow a repository to N rooms in total", "pool expand to 6", ["--repo", "--source", "--json"]},
   Entry{"pool register", "PATH", "Register an existing independent clone", "--pool ./team pool register ./repo-0 --repo api", "--name" <> repo},
   Entry{"pool set-sync", "POLICY", "Set when the repository fetches", "pool set-sync on-book --dry-run", ["--repo", "--dry-run", "--json"]},
   Entry{"pool import", "FILE", "Preview a Python Repo Pool v1 JSON file", "--pool ./team pool import ./old/repo-pool.json --root ./old --repo api", "--root" <> "--legacy-stopped" <> repo},
   Entry{"maintenance", "", "Inspect rooms and merged branches", "maintenance", ["--repo", "--json"]},
   Entry{"maintenance remove", "[ROOM BRANCH]", "Review merged local branches before removal", "maintenance remove repo-0 fix/login", ["--dry-run", "--apply", "--json"]},
   Entry{"instructions", "", "Generate instructions for coding agents", "instructions --repo api", ["--repo"]},
   Entry{"help", "[COMMAND]", "Learn about a command", "help pool create", []},
   Entry{"help commands", "", "Show all commands and options", "help commands", []},
   Entry{"--version", "", "Show the installed version", "--version --details", ["--details"]}]

def name(e: Entry) -> String:
  Entry{key, _, _, _, _} = e
  key

def options(e: Entry) -> +List<String>:
  Entry{_, _, _, _, opts} = e
  opts

def usage(e: Entry) -> String:
  Entry{key, +args, _, _, _} = e
  key ++ Bool.pick(String, String.is_empty(args), "", " " ++ args)

def hint(key: String) -> String:
  match key:
    case "book":
      "Repeat the same task after a lost reply to get the same room.\nChoose --repo NAME when the pool has several repositories.\nUse a distinct --session NAME for each worker outside a Codex thread."
    case "room":
      "Verify the current booking without refreshing it. Choose --path or --json."
    case "resume":
      "Use the same session in a new shell to refresh its heartbeat."
    case "leave":
      "Save your work on a task branch first. Returning may switch to the base branch."
    case "retry":
      "Resolve the cause and confirm the previous operation and Git have stopped."
    case "status":
      "A room name shows details. --fast skips Git checks. An unreserved room may be unavailable."
    case "history":
      "Show 30 final events by default. --limit 0 includes all matches and is the watch default."
    case "doctor":
      "Use --sandbox to check local access. Only --probe-remote contacts a remote."
    case "pool":
      "Show registered rooms and settings. Use status for live availability."
    case "pool create":
      "Omit N for one room. N is the total, from 1 to 1000. Default to main, origin and on-book."
    case "pool expand":
      "With two rooms, expand to 3 adds one. A smaller target removes nothing."
    case "pool register":
      "Use --pool PATH and --repo NAME for a new pool. Add --sync none for a local-only clone."
    case "pool set-sync":
      "Return all rooms first. Choose on-book, both (booking and return) or none."
    case "pool import":
      "Requires --root DIR and --repo NAME. Preview first. Settle all bookings and stop Python before --legacy-stopped."
    case "maintenance":
      "This report is read-only. Use maintenance remove to review local branches."
    case "maintenance remove":
      "Choose by number or supply a room and branch. Enter cancels.\nScripts must use full local refs and commit IDs from maintenance --json.\n  git inn maintenance remove ROOM REF TIP [ROOM REF TIP ...] (--dry-run | --apply)"
    case "instructions":
      "Write Markdown to standard output."
    case _:
      ""

def option(key: String) -> String:
  match key:
    case "--pool":
      "--pool PATH           Select the pool instead of using REPO_POOL or discovery"
    case "--session":
      "--session NAME        Override CODEX_THREAD_ID and GIT_INN_SESSION"
    case "--repo":
      "--repo NAME           Select a repository"
    case "--json":
      "--json                Print a structured result"
    case "--path":
      "--path                Print only the verified room path"
    case "--details":
      "--details             Include more detail"
    case "--interval":
      "--interval SECONDS    Set the watch interval (default 3)"
    case "--watch":
      "--watch               Refresh the terminal view"
    case "--color":
      "--color MODE          Choose auto, always or never"
    case "--width":
      "--width COLUMNS       Set table width (40 to 4096)"
    case "--table":
      "--table               Print a table even when redirected"
    case "--owner":
      "--owner ID            Filter events by owner"
    case "--before":
      "--before SEQUENCE     Select earlier events"
    case "--limit":
      "--limit N             Show at most N events (0 for all)"
    case "--include-heartbeats":
      "--include-heartbeats  Include booking refreshes"
    case "--fast":
      "--fast                Show reservations without inspecting Git"
    case "--stale-minutes":
      "--stale-minutes N     Flag inactive bookings after N minutes (default 60)"
    case "--sandbox":
      "--sandbox             Check the current environment"
    case "--probe-remote":
      "--probe-remote        Probe remote access with --sandbox"
    case "--name":
      "--name NAME           Set the pool or room name"
    case "--time-zone":
      "--time-zone IANA_ID   Set the pool time zone (default UTC)"
    case "--source":
      "--source SOURCE       Supply the original clone source"
    case "--base-branch":
      "--base-branch BRANCH  Set the base branch (default main)"
    case "--remote":
      "--remote NAME         Set the Git remote (default origin)"
    case "--sync":
      "--sync POLICY         Choose on-book (default), both or none"
    case "--root":
      "--root DIR            Locate the original clones"
    case "--legacy-stopped":
      "--legacy-stopped      Confirm the old client is stopped and import"
    case "--dry-run":
      "--dry-run             Preview without applying changes"
    case "--apply":
      "--apply               Remove the exact reviewed selections"
    case _:
      ""

def describe(opts: +List<String>) -> String:
  match opts:
    case Nil{}:
      ""
    case key <> rest:
      "\n  " ++ option(key) ++ describe(rest)

def label(parts: +List<String>) -> String:
  match parts:
    case key <> +value <> _:
      key ++ Bool.pick(String, String.is_empty(value), "", " " ++ value)
    case _:
      ""

def labels(opts: +List<String>) -> +List<String>:
  match opts:
    case Nil{}:
      []
    case key <> rest:
      label(String.split(option(key), ' ')) <> labels(rest)

def line(+key: String, purpose: String) -> String:
  "  " ++ key ++ String.repeat(" ", Nat.sub(16n, String.length(key))) ++ purpose

def heading(key: String) -> String:
  match key:
    case "book":
      "\nYour booking\n"
    case "status":
      "\n\nOverview\n"
    case "pool":
      "\n\nAdministration\n"
    case "help":
      "\n\n"
    case _:
      "\n"

def brief(+key: String, purpose: String) -> String:
  match key:
    case "book":
      heading(key) ++ line("book \"Task\"", purpose)
    case "help":
      heading(key) ++ line("help COMMAND", purpose)
    case "help commands":
      "\n" ++ line(key, purpose)
    case other:
      Bool.pick(String, String.contains(other, " "), "", heading(other) ++ line(other, purpose))

def index(xs: +List<Entry>, +full: Bool, +group: String) -> String:
  match xs:
    case Nil{}:
      ""
    case +e <> rest:
      Entry{+key, _, +purpose, _, opts} = e
      tail = index(rest, full, group)
      detail = "\n  " ++ usage(e) ++ "\n    " ++ purpose ++ Bool.pick(String, List.is_empty(&2, String, opts), "", "\n    " ++ String.join(labels(opts), " "))
      Bool.pick(String, full, Bool.pick(String, String.starts_with(key, group), detail, ""), brief(key, purpose)) ++ tail

def short() -> String:
  "The Git Inn — A Bend & Breakfast for Git clones.\nUsage  git inn [--pool PATH] COMMAND [OPTIONS]\n" ++ index(entries(), False{}, "")

def commands() -> String:
  "git inn [--pool PATH] COMMAND [OPTIONS]\nUse git inn help COMMAND or git inn COMMAND -h for examples."
  ++ index(entries(), True{}, "") ++ "\n  maintenance remove ROOM REF TIP [ROOM REF TIP ...] (--dry-run | --apply)"

def page(+e: Entry) -> String:
  Entry{+key, _, purpose, example, opts} = e
  sub = Bool.pick(String, C.contains(["pool", "maintenance"], key), "\n\nSubcommands" ++ index(entries(), True{}, key ++ " "), "")
  "git inn " ++ usage(e) ++ "\n\n" ++ purpose ++ "\n" ++ hint(key)
  ++ "\n\n  git inn " ++ example ++ sub ++ "\n" ++ describe("--pool" <> opts)

def find(xs: +List<Entry>, +key: String) -> Maybe<&2, Entry>:
  match xs:
    case Nil{}:
      None{}
    case +e <> rest:
      Bool.pick(Maybe<&2, Entry>, String.eq(name(e), key), Some{e}, find(rest, key))
