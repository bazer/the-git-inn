import Base

# Only an explicit private lease response can include the credential column.
# History has no private mode.
type Projection is Data:
  PublicLease{}
  PrivateLease{}
  PublicHistory{}

def status(show: Bool) -> Projection:
  match show:
    case True{}:
      PrivateLease{}
    case False{}:
      PublicLease{}

def history() -> Projection:
  PublicHistory{}

def token_column(view: Projection) -> String:
  match view:
    case PrivateLease{}:
      ",'token',l.token"
    case _:
      ""
