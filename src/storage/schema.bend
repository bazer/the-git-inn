import Base
import ../application/common.bend as C
import ./db.bend as D

def latest() -> String:
  "5"

def create_v1(+db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    D.exec(db, "CREATE TABLE settings(singleton INTEGER PRIMARY KEY CHECK(singleton=1), id TEXT UNIQUE NOT NULL, root TEXT NOT NULL, name TEXT NOT NULL)")
    D.exec(db, "CREATE TABLE repositories(name TEXT PRIMARY KEY NOT NULL, base_branch TEXT NOT NULL)")
    D.exec(db, "CREATE TABLE checkouts(name TEXT PRIMARY KEY NOT NULL, repository TEXT NOT NULL REFERENCES repositories(name), path TEXT UNIQUE NOT NULL)")
    D.exec(db, "CREATE TABLE leases(checkout TEXT PRIMARY KEY NOT NULL REFERENCES checkouts(name), "
      ++ "reservation_id TEXT NOT NULL UNIQUE, owner TEXT NOT NULL CHECK(length(owner)>0), token TEXT NOT NULL UNIQUE, "
      ++ "task TEXT NOT NULL CHECK(length(task)>0), claimed_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, "
      ++ "state TEXT NOT NULL, operation TEXT NOT NULL, CHECK((state='claiming' AND operation='claim') OR "
      ++ "(state='claimed' AND operation='') OR (state='releasing' AND operation='release') OR "
      ++ "(state='blocked' AND operation IN ('claim','release'))))")
    D.exec(db, "CREATE TABLE events(sequence INTEGER PRIMARY KEY AUTOINCREMENT, at INTEGER NOT NULL, kind TEXT NOT NULL, "
      ++ "checkout TEXT NOT NULL REFERENCES checkouts(name), reservation_id TEXT NOT NULL, owner TEXT NOT NULL, task TEXT NOT NULL, operation TEXT NOT NULL)")
    D.exec(db, "CREATE INDEX events_checkout ON events(checkout,sequence DESC)")

# Widen the constraint in place without replacing the referenced table.
def from_v4(+db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    D.exec(db, "ALTER TABLE repositories RENAME COLUMN sync_mode TO previous_mode")
    D.exec(db, "ALTER TABLE repositories ADD COLUMN sync_mode TEXT NOT NULL DEFAULT 'none' CHECK(sync_mode IN ('none','ff-only','both','on-claim'))")
    D.exec(db, "UPDATE repositories SET sync_mode=previous_mode")
    D.exec(db, "ALTER TABLE repositories DROP COLUMN previous_mode")
    D.exec(db, "PRAGMA user_version=" ++ latest())

def from_v3(+db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    D.exec(db, "ALTER TABLE settings ADD COLUMN time_zone TEXT NOT NULL DEFAULT 'UTC'")
    from_v4(db)

def from_v2(+db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    D.exec(db, "CREATE TABLE imports(sha256 TEXT PRIMARY KEY NOT NULL, repository TEXT NOT NULL REFERENCES repositories(name), "
      ++ "root TEXT NOT NULL, imported_at INTEGER NOT NULL, checkouts INTEGER NOT NULL, leases INTEGER NOT NULL, events INTEGER NOT NULL, metadata TEXT NOT NULL)")
    D.exec(db, "ALTER TABLE events ADD COLUMN source_id TEXT")
    D.exec(db, "ALTER TABLE events ADD COLUMN source_json TEXT")
    from_v3(db)

# Version 1 had no network operations. Existing repositories must keep that
# behavior, including when a lease is recovered across the upgrade.
def upgrade(+db: U32, v: String) -> C.TaskIO(Unit):
  match v:
    case "1":
      do C.TaskIO<Unit>:
        D.exec(db, "ALTER TABLE repositories ADD COLUMN remote TEXT NOT NULL DEFAULT 'origin'")
        D.exec(db, "ALTER TABLE repositories ADD COLUMN sync_mode TEXT NOT NULL DEFAULT 'none' CHECK(sync_mode IN ('none','ff-only'))")
        D.exec(db, "ALTER TABLE repositories ADD COLUMN remote_identity TEXT NOT NULL DEFAULT ''")
        D.exec(db, "ALTER TABLE leases ADD COLUMN error TEXT NOT NULL DEFAULT ''")
        D.exec(db, "ALTER TABLE leases ADD COLUMN pulled_at INTEGER")
        D.exec(db, "ALTER TABLE events ADD COLUMN error TEXT NOT NULL DEFAULT ''")
        D.exec(db, "ALTER TABLE events ADD COLUMN head TEXT NOT NULL DEFAULT ''")
        from_v2(db)
    case "2":
      from_v2(db)
    case "3":
      from_v3(db)
    case "4":
      from_v4(db)
    case "5":
      C.TaskIO.pure(Unit, Unit{})
    case _:
      C.fail(Unit, 2, "schema_version", "Unsupported database version.")

def version(db: U32) -> C.TaskIO(String):
  D.scalar(db, "SELECT CAST(user_version AS TEXT) FROM pragma_user_version", [])

# Return whether the caller owns an open upgrade transaction. Recheck
# the schema under the lock in case another client upgraded it first.
def begin_upgrade(+db: U32, v: String) -> C.TaskIO(Bool):
  match v:
    case "5":
      C.TaskIO.pure(Bool, False{})
    case _:
      do C.TaskIO<Bool>:
        D.exec(db, "BEGIN IMMEDIATE")
        current : String <- version(db)
        upgrade(db, current)
        return True{}

def stage(+db: U32) -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    v : String <- version(db)
    begin_upgrade(db, v)

# Ordinary commands call this after argument validation, before using v5.
# Import and set-sync manage their own transaction and preview semantics.
def ensure(+db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    upgrading : Bool <- stage(db)
    Bool.pick(C.TaskIO(Unit), upgrading, D.exec(db, "COMMIT"), C.TaskIO.pure(Unit, Unit{}))
