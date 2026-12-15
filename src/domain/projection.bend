import Base

# Only public projections are representable. Session credentials stay in storage.
type Projection is Data:
  PublicLease{}
  PublicHistory{}

def status() -> Projection:
  PublicLease{}

def history() -> Projection:
  PublicHistory{}

def token_column(view: Projection) -> String:
  match view:
    case PublicLease{}:
      ""
    case PublicHistory{}:
      ""
