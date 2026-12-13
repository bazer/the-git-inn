import Base
import ../application/common.bend as C
import ./db.bend as D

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

def from_v3(+db: U32) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    D.exec(db, "ALTER TABLE settings ADD COLUMN time_zone TEXT NOT NULL DEFAULT 'UTC'")
    D.exec(db, "PRAGMA user_version=4")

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
      C.TaskIO.pure(Unit, Unit{})
    case _:
      C.fail(Unit, 2, "schema_version", "Unsupported database version.")

def version(db: U32) -> C.TaskIO(String):
  D.scalar(db, "SELECT CAST(user_version AS TEXT) FROM pragma_user_version", [])

def migrate(+db: U32, v: String, preview: Bool) -> C.TaskIO(Unit):
  match v preview:
    case "4" _:
      C.TaskIO.pure(Unit, Unit{})
    case previous True{}:
      # Closing the dry-run connection rolls back even the schema changes.
      do C.TaskIO<Unit>:
        D.exec(db, "BEGIN")
        upgrade(db, previous)
    case _ False{}:
      do C.TaskIO<Unit>:
        D.exec(db, "BEGIN IMMEDIATE")
        current : String <- version(db)
        upgrade(db, current)
        D.exec(db, "COMMIT")
