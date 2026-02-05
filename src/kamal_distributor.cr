require "kemal"
require "db"
require "sqlite3"
require "json"

DATABASE_PATH = ENV.fetch("DATABASE_PATH", "./data/distributor.db")

# Ensure data directory exists
Dir.mkdir_p(File.dirname(DATABASE_PATH))

DB_POOL = DB.open("sqlite3://#{DATABASE_PATH}")

# Initialize database schema
DB_POOL.exec <<-SQL
  CREATE TABLE IF NOT EXISTS slice_assignments (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    run_id TEXT NOT NULL,
    slice_index INTEGER NOT NULL,
    slice_total INTEGER NOT NULL,
    files TEXT NOT NULL,
    created_at TEXT DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(run_id, slice_index)
  )
SQL

DB_POOL.exec <<-SQL
  CREATE TABLE IF NOT EXISTS file_timings (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    file_path TEXT NOT NULL UNIQUE,
    duration_ms INTEGER NOT NULL,
    updated_at TEXT DEFAULT CURRENT_TIMESTAMP
  )
SQL

struct SliceRequest
  include JSON::Serializable
  property run_id : String
  property slice_index : Int32
  property slice_total : Int32
  property files : Array(String)
end

struct SliceResponse
  include JSON::Serializable
  property files : Array(String)

  def initialize(@files)
  end
end

# Get timing for a file, returns default if unknown
def get_timing(file : String) : Int64
  result = DB_POOL.query_one?("SELECT duration_ms FROM file_timings WHERE file_path = ?", file, as: Int64)
  result || 1000_i64  # default 1 second for unknown files
end

# Distribute files across slices using timing data
def distribute_files(files : Array(String), slice_total : Int32) : Array(Array(String))
  # Sort files by timing (slowest first for better distribution)
  files_with_timing = files.map { |f| {f, get_timing(f)} }
  files_with_timing.sort_by! { |_, timing| -timing }

  # Initialize slices with total time tracking
  slices = Array.new(slice_total) { [] of String }
  slice_times = Array.new(slice_total, 0_i64)

  # Greedy assignment: assign each file to the slice with lowest total time
  files_with_timing.each do |file, timing|
    min_index = slice_times.each_with_index.min_by { |time, _| time }[1]
    slices[min_index] << file
    slice_times[min_index] += timing
  end

  slices
end

post "/slice" do |env|
  env.response.content_type = "application/json"

  begin
    request = SliceRequest.from_json(env.request.body.not_nil!)

    # Check for existing assignment (deterministic reruns)
    existing = DB_POOL.query_one?(
      "SELECT files FROM slice_assignments WHERE run_id = ? AND slice_index = ?",
      request.run_id, request.slice_index,
      as: String
    )

    if existing
      SliceResponse.new(Array(String).from_json(existing)).to_json
    else
      # Calculate distribution for all slices
      all_slices = distribute_files(request.files, request.slice_total)

      # Store all slice assignments for this run
      all_slices.each_with_index do |slice_files, index|
        DB_POOL.exec(
          "INSERT OR IGNORE INTO slice_assignments (run_id, slice_index, slice_total, files) VALUES (?, ?, ?, ?)",
          request.run_id, index, request.slice_total, slice_files.to_json
        )
      end

      SliceResponse.new(all_slices[request.slice_index]).to_json
    end
  rescue ex
    env.response.status_code = 400
    {error: ex.message}.to_json
  end
end

struct TimingsRequest
  include JSON::Serializable
  property timings : Hash(String, Int64)
end

post "/timings" do |env|
  env.response.content_type = "application/json"

  begin
    request = TimingsRequest.from_json(env.request.body.not_nil!)

    request.timings.each do |file_path, duration_ms|
      DB_POOL.exec(
        "INSERT INTO file_timings (file_path, duration_ms, updated_at) VALUES (?, ?, CURRENT_TIMESTAMP)
         ON CONFLICT(file_path) DO UPDATE SET duration_ms = ?, updated_at = CURRENT_TIMESTAMP",
        file_path, duration_ms, duration_ms
      )
    end

    {status: "ok", count: request.timings.size}.to_json
  rescue ex
    env.response.status_code = 400
    {error: ex.message}.to_json
  end
end

get "/health" do |env|
  env.response.content_type = "application/json"
  {status: "ok"}.to_json
end

Kemal.config.port = ENV.fetch("PORT", "3000").to_i
Kemal.run
