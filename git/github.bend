import Base
import ./remote.bend as Remote
import ./local.bend as Git
import ../application/common.bend as C

# Only accept complete, conventional GitHub addresses. Other authorities,
# userinfo, query strings and fragments must never reach the projection.
def address(+url: String, prefixes: +List<String>) -> String:
  match prefixes:
    case Nil{}:
      ""
    case +prefix <> rest:
      Bool.pick(String, String.starts_with(url, prefix), String.drop(url, String.length(prefix)), address(url, rest))

def strip(+value: String, +suffix: String) -> String:
  +size = Nat.sub(String.length(value), String.length(suffix))
  Bool.pick(String, String.eq(String.drop(value, size), suffix), String.take(value, size), value)

def owner_char(+c: Char) -> Bool:
  Char.is_alpha(c) || Char.is_digit(c) || Char.is_eq(c, '-')

def slug(parts: +List<String>, fallback: String) -> String:
  match parts:
    case +owner <> raw <> Nil{}:
      +repo = strip(raw, ".git")
      user = C.initial(owner) && Nat.is_le(String.length(owner), 39n)
        && List.all(~&2, ~Char, ~(c => owner_char(c)), String.to_list(owner))
        && Bool.not(String.contains(owner, "--") || String.starts_with(String.reverse(owner), "-"))
      project = Bool.not(C.contains(["", ".", ".."], repo)) && Nat.is_le(String.length(repo), 100n)
        && List.all(~&2, ~Char, ~(c => C.valid_char(c)), String.to_list(repo))
      Bool.pick(String, user && project, owner ++ "/" ++ repo, fallback)
    case _:
      fallback

# Validate and project the same observation, even if Git config changes
# during lookup. Unbound local repositories need no remote.
def verify(path: String, url: String, expected: String) -> C.TaskIO(Unit):
  match expected:
    case "":
      C.TaskIO.pure(Unit, Unit{})
    case saved:
      do C.TaskIO<Unit>:
        actual : String <- Remote.url_identity(path, url)
        C.require(String.eq(actual, saved), 4, "remote_changed", "Cannot verify the registered fetch remote.")

def repository(+path: String, remote: String, expected: String, fallback: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    # Bound output before decoding or splitting a potentially huge URL.
    r : Result<&1, &1, U32 & String, U32 & (String & String)> <-
      C.lift(Result<&1, &1, U32 & String, U32 & (String & String)>,
        Process.run("env", Git.git_args(path, ["remote", "get-url", "--", remote], []), "", 512, 15000))
    +url : String = Git.line(Git.result(r))
    verify(path, url, expected)
    tail : String = address(url, ["https://github.com/", "http://github.com/", "git@github.com:",
      "ssh://git@github.com/", "ssh://github.com/", "git://github.com/"])
    return slug(String.split(strip(tail, "/"), '/'), fallback)
