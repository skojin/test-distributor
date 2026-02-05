module Timings
  # EWMA alpha: 0.3 = 30% weight to new value, 70% to historical
  EWMA_ALPHA = 0.3

  def self.normalize_path(path : String) : String
    path.lchop("./")
  end

  # Expects already normalized paths
  def self.get_batch(db : DB::Database, paths : Array(String)) : Hash(String, Int64)
    return {} of String => Int64 if paths.empty?

    placeholders = paths.map { "?" }.join(", ")

    result = {} of String => Int64
    db.query("SELECT file_path, duration_ms FROM file_timings WHERE file_path IN (#{placeholders})", args: paths) do |rs|
      rs.each do
        result[rs.read(String)] = rs.read(Int64)
      end
    end
    result
  end

  def self.get_flaky_batch(db : DB::Database, paths : Array(String)) : Hash(String, String)
    return {} of String => String if paths.empty?
    placeholders = paths.map { "?" }.join(", ")
    result = {} of String => String
    db.query("SELECT file_path, flaky_at FROM file_timings WHERE flaky_at IS NOT NULL AND file_path IN (#{placeholders})", args: paths) do |rs|
      rs.each { result[rs.read(String)] = rs.read(String) }
    end
    result
  end

  SORT_COLUMNS = {
    "name"        => "file_path ASC",
    "timing"      => "duration_ms DESC",
    "updated"     => "updated_at DESC",
    "flaky"       => "flaky_at DESC",
    "flaky_count" => "flaky_count DESC",
  }

  def self.get_all(db : DB::Database, sort : String? = nil)
    sort = SORT_COLUMNS.has_key?(sort) ? sort : "timing"
    order = SORT_COLUMNS[sort]
    files = [] of {file: String, duration_ms: Int64, flaky_at: String?, flaky_count: Int32, updated_at: String}
    db.query("SELECT file_path, duration_ms, flaky_at, flaky_count, updated_at FROM file_timings ORDER BY #{order}") do |rs|
      rs.each { files << {file: rs.read(String), duration_ms: rs.read(Int64), flaky_at: rs.read(String?), flaky_count: rs.read(Int32), updated_at: rs.read(String)} }
    end
    {files, sort}
  end

  def self.save_flaky_at(db : DB::Database, paths : Array(String))
    return if paths.empty?
    placeholders = paths.map { "?" }.join(", ")
    db.exec(
      "UPDATE file_timings SET flaky_at = CURRENT_TIMESTAMP, flaky_count = flaky_count + 1 WHERE file_path IN (#{placeholders})",
      args: paths
    )
  end

  def self.save(db : DB::Database, timings : Hash(String, Int64), *, failed : Array(String) = [] of String)
    return if timings.empty?

    failed_set = failed.map { |f| normalize_path(f) }.to_set
    normalized = timings.map { |path, duration| {normalize_path(path), duration} }
    green, red = normalized.partition { |path, _| !failed_set.includes?(path) }

    unless green.empty?
      placeholders = green.join(", ") { "(?, ?, CURRENT_TIMESTAMP)" }
      args = [] of DB::Any
      green.each { |(path, duration)| args << path; args << duration }
      db.exec(
        "INSERT INTO file_timings (file_path, duration_ms, updated_at) VALUES #{placeholders}
         ON CONFLICT(file_path) DO UPDATE SET
           duration_ms = CAST(#{EWMA_ALPHA} * excluded.duration_ms + #{1 - EWMA_ALPHA} * file_timings.duration_ms AS INTEGER),
           updated_at = CURRENT_TIMESTAMP",
        args: args
      )
    end

    unless red.empty?
      placeholders = red.join(", ") { "(?, ?, CURRENT_TIMESTAMP)" }
      args = [] of DB::Any
      red.each { |(path, duration)| args << path; args << duration }
      db.exec(
        "INSERT OR IGNORE INTO file_timings (file_path, duration_ms, updated_at) VALUES #{placeholders}",
        args: args
      )
    end
  end
end
