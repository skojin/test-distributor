require "spec"
require "db"
require "sqlite3"
require "../src/lib/schema"
require "../src/lib/timings"
require "../src/lib/slice_distributor"
require "../src/lib/slices"

def setup_test_db : DB::Database
  db = DB.open("sqlite3:%3Amemory%3A")
  Schema.init(db)
  db
end
