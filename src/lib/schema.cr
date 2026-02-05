module Schema
  TABLES = {
    "runs" => <<-SQL,
      CREATE TABLE runs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        run_key TEXT NOT NULL UNIQUE,
        public_key TEXT NOT NULL,
        slice_total INTEGER NOT NULL,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    SQL
    "slices" => <<-SQL,
      CREATE TABLE slices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        run_id INTEGER NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
        slice_index INTEGER NOT NULL,
        estimated_ms INTEGER NOT NULL DEFAULT 0,
        runner_url TEXT,
        run_attempt INTEGER NOT NULL DEFAULT 0,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP,
        edited_at TEXT,
        UNIQUE(run_id, slice_index)
      )
    SQL
    "slice_files" => <<-SQL,
      CREATE TABLE slice_files (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        slice_id INTEGER NOT NULL REFERENCES slices(id) ON DELETE CASCADE,
        file_path TEXT NOT NULL,
        position INTEGER NOT NULL DEFAULT 0, -- reorder via edit UI
        failed INTEGER NOT NULL DEFAULT 0, -- boolean
        flaky_attempt INTEGER NOT NULL DEFAULT 0, -- attempt N when flaky detected (0 = not flaky)
        duration_ms INTEGER,
        estimated_ms INTEGER,
        UNIQUE(slice_id, file_path)
      )
    SQL
    "file_timings" => <<-SQL,
      CREATE TABLE file_timings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        file_path TEXT NOT NULL UNIQUE,
        duration_ms INTEGER NOT NULL,
        flaky_at TEXT,
        flaky_count INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    SQL
  }

  INDEXES = [
    "CREATE INDEX IF NOT EXISTS idx_runs_public_key ON runs(public_key)",
  ]

  def self.init(db : DB::Database)
    TABLES.each do |name, create_sql|
      columns = get_columns(db, name)
      if columns.nil?
        db.exec(create_sql)
      elsif columns != get_columns_from_sql(create_sql)
        db.exec("DROP TABLE #{name}")
        db.exec(create_sql)
      end
    end

    INDEXES.each { |sql| db.exec(sql) }
  end

  private def self.get_columns(db : DB::Database, table : String) : Array(String)?
    columns = [] of String
    db.query("PRAGMA table_info(#{table})") do |rs|
      rs.each do
        rs.read(Int32)             # cid
        columns << rs.read(String) # name
        rs.read(String)            # type
        rs.read(Int32)             # notnull
        rs.read(String?)           # dflt_value
        rs.read(Int32)             # pk
      end
    end
    columns.empty? ? nil : columns
  end

  private def self.get_columns_from_sql(sql : String) : Array(String)
    sql.lines
      .map(&.strip)
      .select { |l| l.match(/^\w/) && !l.starts_with?("CREATE") && !l.starts_with?("UNIQUE") }
      .map { |l| l.split(/\s+/).first.rstrip(",") }
  end
end
