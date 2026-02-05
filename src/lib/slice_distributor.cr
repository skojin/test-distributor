require "json"
require "random/secure"
require "./timings"
require "./run_lock"

module SliceDistributor
  alias Result = NamedTuple(files: Array(String), estimated_ms: Int64, public_key: String, slice_id: Int64, run_id: Int64)

  def self.generate_public_key : String
    Random::Secure.hex(8)
  end

  def self.distribute(db : DB::Database, *, run_id : String, files : Array(String), slice_index : Int32, slice_total : Int32) : Result
    raise ArgumentError.new("slice_index must be between 1 and #{slice_total}") unless slice_index >= 1 && slice_index <= slice_total

    if cached = get_cached(db, run_id: run_id, slice_index: slice_index)
      return cached
    end

    RunLock.with_run_lock(run_id) do
      if cached = get_cached(db, run_id: run_id, slice_index: slice_index)
        next cached
      end

      public_key = generate_public_key
      slices, slice_times = build_slices(db, files: files, slice_total: slice_total)
      save_assignments(db, run_id: run_id, slice_total: slice_total, slices: slices, slice_times: slice_times, public_key: public_key)

      row = db.query_one(
        "SELECT s.id, s.run_id, r.public_key FROM slices s JOIN runs r ON r.id = s.run_id WHERE r.run_key = ? AND s.slice_index = ?",
        run_id, slice_index, as: {Int64, Int64, String}
      )
      {files: slices[slice_index - 1], estimated_ms: slice_times[slice_index - 1], public_key: row[2], slice_id: row[0], run_id: row[1]}
    end
  end

  private def self.build_slices(db : DB::Database, *, files : Array(String), slice_total : Int32) : {Array(Array(String)), Array(Int64)}
    files = files.map { |f| Timings.normalize_path(f) }.uniq
    timings = Timings.get_batch(db, files)

    known, unknown = files.partition { |f| timings.has_key?(f) }

    # Known files: greedy by timing (slowest first to least loaded slice)
    slices = Array.new(slice_total) { [] of String }
    slice_times = Array.new(slice_total, 0_i64)

    known.sort_by { |f| -timings[f] }.each do |file|
      min_index = slice_times.each_with_index.min_by { |time, _| time }[1]
      slices[min_index] << file
      slice_times[min_index] += timings[file]
    end

    # Unknown files: distribute across slices (least loaded first)
    order = slice_times.each_with_index.to_a.sort_by { |time, _| time }.map { |_, i| i }
    unknown.each_with_index do |file, i|
      slices[order[i % slice_total]] << file
    end

    {slices, slice_times}
  end

  private def self.get_cached(db : DB::Database, *, run_id : String, slice_index : Int32) : Result?
    row = db.query_one?(
      "SELECT s.estimated_ms, r.public_key, s.id, s.run_id FROM slices s " \
      "JOIN runs r ON r.id = s.run_id " \
      "WHERE r.run_key = ? AND s.slice_index = ?",
      run_id, slice_index,
      as: {Int64, String, Int64, Int64}
    )
    return nil unless row

    files = [] of String
    db.query("SELECT file_path FROM slice_files WHERE slice_id = ? ORDER BY position, id", row[2]) do |rs|
      rs.each { files << rs.read(String) }
    end

    {files: files, estimated_ms: row[0], public_key: row[1], slice_id: row[2], run_id: row[3]}
  end

  private def self.save_assignments(db : DB::Database, *, run_id : String, slice_total : Int32, slices : Array(Array(String)), slice_times : Array(Int64), public_key : String)
    return if slices.empty?

    timings = Timings.get_batch(db, slices.flatten)

    db.exec("INSERT OR IGNORE INTO runs (run_key, public_key, slice_total) VALUES (?, ?, ?)", run_id, public_key, slice_total)
    db_run_id = db.query_one("SELECT id FROM runs WHERE run_key = ?", run_id, as: Int64)

    sa_placeholders = slices.map { "(?, ?, ?)" }.join(", ")
    sa_args = [] of DB::Any
    slices.each_with_index do |_, index|
      sa_args << db_run_id
      sa_args << index + 1
      sa_args << slice_times[index]
    end
    db.exec(
      "INSERT OR IGNORE INTO slices (run_id, slice_index, estimated_ms) VALUES #{sa_placeholders}",
      args: sa_args
    )

    slice_ids = {} of Int32 => Int64
    db.query("SELECT id, slice_index FROM slices WHERE run_id = ?", db_run_id) do |rs|
      rs.each do
        id = rs.read(Int64)
        idx = rs.read(Int32)
        slice_ids[idx] = id
      end
    end

    sf_rows = [] of String
    sf_args = [] of DB::Any
    slices.each_with_index do |files, index|
      slice_id = slice_ids[index + 1]
      files.each_with_index do |file, pos|
        sf_rows << "(?, ?, ?, ?)"
        sf_args << slice_id
        sf_args << file
        sf_args << pos
        sf_args << timings[file]?
      end
    end
    unless sf_rows.empty?
      db.exec(
        "INSERT OR IGNORE INTO slice_files (slice_id, file_path, position, estimated_ms) VALUES #{sf_rows.join(", ")}",
        args: sf_args
      )
    end
  end
end
