def edit_enabled?
  ENV["TD_EDIT_ENABLED"]? == "1"
end

def sort_link(label : String, col : String, sort : String?, arrow : String) : String
  indicator = sort == col ? " #{arrow}" : ""
  %(<a href="?sort=#{col}">#{label}#{indicator}</a>)
end

def format_duration(ms : Int64) : String
  if ms < 1000
    "#{ms}ms"
  else
    total_sec = ms // 1000
    if total_sec >= 60
      min = total_sec // 60
      sec = total_sec % 60
      sec > 0 ? "#{min}m#{sec}s" : "#{min}m"
    else
      "#{total_sec}s"
    end
  end
end

#
def resolve_run(env) : {String, String, Projects::Project, Int64, String}?
  name = env.params.url["name"]
  key = env.params.url["key"] # public_key or compose: public_key-run_id
  project = Projects.project_by_name(name)
  return nil unless project

  if key.includes?('-')
    auth_key, run_id_str = key.split('-', 2)
    run_id = run_id_str.to_i64?
    return nil unless run_id
    return nil unless Runs.exists?(project.db, auth_key)
    public_key = project.db.query_one?("SELECT public_key FROM runs WHERE id = ?", run_id, as: String)
    return nil unless public_key
    {name, key, project, run_id, public_key}
  else
    run_id = project.db.query_one?("SELECT id FROM runs WHERE public_key = ?", key, as: Int64)
    return nil unless run_id
    {name, key, project, run_id, key}
  end
end

module UiRoutes
  get "/:name/:key/slices" do |env|
    ctx = resolve_run(env)
    halt env, status_code: 404, response: "Not found" unless ctx
    name, _, project, run_id, public_key = ctx

    slices = [] of {index: Int32, file_count: Int32, estimated_ms: Int64, actual_ms: Int64, failed_count: Int32, flaky_count: Int32, created_at: String}
    project.db.query(<<-SQL, run_id) do |rs|
      SELECT
        s.slice_index,
        s.created_at,
        s.estimated_ms,
        COALESCE(SUM(sf.duration_ms), 0) AS actual_ms,
        COUNT(*) AS file_count,
        SUM(sf.failed) AS failed_count,
        SUM(CASE WHEN sf.flaky_attempt > 0 THEN 1 ELSE 0 END) AS flaky_count
      FROM slices s
      JOIN slice_files sf ON sf.slice_id = s.id
      WHERE s.run_id = ?
      GROUP BY s.slice_index
      ORDER BY s.slice_index
      SQL
      rs.each do
        slices << {
          index:        rs.read(Int32),
          created_at:   rs.read(String),
          estimated_ms: rs.read(Int64),
          actual_ms:    rs.read(Int64),
          file_count:   rs.read(Int32),
          failed_count: rs.read(Int32),
          flaky_count:  rs.read(Int32),
        }
      end
    end

    halt env, status_code: 404, response: "Not found" if slices.empty?

    render "src/views/slices.ecr"
  end

  get "/:name/:key/slices/:index" do |env|
    ctx = resolve_run(env)
    halt env, status_code: 404, response: "Not found" unless ctx
    name, key, project, run_id, public_key = ctx
    index = env.params.url["index"].to_i

    row = project.db.query_one?(
      "SELECT s.estimated_ms, s.runner_url, r.slice_total, s.created_at, s.id " \
      "FROM slices s JOIN runs r ON r.id = s.run_id " \
      "WHERE s.run_id = ? AND s.slice_index = ?",
      run_id, index,
      as: {Int64, String?, Int32, String, Int64}
    )
    halt env, status_code: 404, response: "Not found" unless row

    estimated_ms, runner_url, slice_total, created_at, slice_id = row
    edit_allowed = edit_enabled? && !key.includes?('-')

    files = [] of {path: String, failed: Bool, flaky_attempt: Int32, actual_ms: Int64, estimated_ms: Int64}
    project.db.query(
      "SELECT sf.file_path, sf.failed, sf.flaky_attempt, COALESCE(sf.duration_ms, 0), COALESCE(sf.estimated_ms, 0) " \
      "FROM slice_files sf " \
      "WHERE sf.slice_id = ? ORDER BY sf.position, sf.id",
      slice_id
    ) do |rs|
      rs.each do
        files << {
          path:          rs.read(String),
          failed:        rs.read(Int32) == 1,
          flaky_attempt: rs.read(Int32),
          actual_ms:     rs.read(Int64),
          estimated_ms:  rs.read(Int64),
        }
      end
    end

    completed_in_ms = files.sum(&.[:actual_ms])

    render "src/views/slice.ecr"
  end

  get "/:name/:key/slices/:index/edit" do |env|
    halt env, status_code: 403, response: "Forbidden" unless edit_enabled?

    ctx = resolve_run(env)
    halt env, status_code: 404, response: "Not found" unless ctx
    name, _, project, run_id, public_key = ctx
    index = env.params.url["index"].to_i

    row = project.db.query_one?(
      "SELECT r.slice_total, s.created_at, s.edited_at, s.id FROM slices s " \
      "JOIN runs r ON r.id = s.run_id " \
      "WHERE s.run_id = ? AND s.slice_index = ?",
      run_id, index,
      as: {Int32, String, String?, Int64}
    )
    halt env, status_code: 404, response: "Not found" unless row

    slice_total, created_at, edited_at, slice_id = row

    files = [] of String
    project.db.query(
      "SELECT sf.file_path FROM slice_files sf " \
      "WHERE sf.slice_id = ? ORDER BY sf.position, sf.id",
      slice_id
    ) do |rs|
      rs.each { files << rs.read(String) }
    end

    render "src/views/slice_edit.ecr"
  end

  put "/:name/:key/slices/:index/edit" do |env|
    halt env, status_code: 403, response: "Forbidden" unless edit_enabled?

    ctx = resolve_run(env)
    halt env, status_code: 404, response: "Not found" unless ctx
    name, _, project, run_id, public_key = ctx
    index = env.params.url["index"].to_i

    row = project.db.query_one?(
      "SELECT s.id FROM slices s " \
      "WHERE s.run_id = ? AND s.slice_index = ?",
      run_id, index,
      as: Int64
    )
    halt env, status_code: 404, response: "Not found" unless row
    slice_id = row

    raw_files = env.params.body["files"].as(String).split(/[\s]+/).reject(&.empty?).uniq
    files_count = raw_files.size

    project.db.transaction do |tx|
      conn = tx.connection
      conn.exec(
        "UPDATE slice_files SET position = position + ? WHERE slice_id = ?",
        files_count, slice_id
      )
      raw_files.each_with_index do |file, i|
        conn.exec(
          "UPDATE slice_files SET position = ? WHERE slice_id = ? AND file_path = ?",
          i, slice_id, file
        )
      end
      conn.exec("UPDATE slices SET edited_at = CURRENT_TIMESTAMP WHERE id = ?", slice_id)
    end

    env.redirect "/#{name}/#{public_key}/slices/#{index}"
  end

  get "/:name/:key/files" do |env|
    ctx = resolve_run(env)
    halt env, status_code: 404, response: "Not found" unless ctx
    name, _, project, run_id, public_key = ctx

    all_files = [] of {file: String, slice_index: Int32, failed: Bool, flaky_attempt: Int32}
    project.db.query(
      "SELECT sf.file_path, s.slice_index, sf.failed, sf.flaky_attempt FROM slice_files sf " \
      "JOIN slices s ON s.id = sf.slice_id " \
      "WHERE s.run_id = ?",
      run_id
    ) do |rs|
      rs.each do
        all_files << {
          file:          rs.read(String),
          slice_index:   rs.read(Int32),
          failed:        rs.read(Int32) == 1,
          flaky_attempt: rs.read(Int32),
        }
      end
    end

    halt env, status_code: 404, response: "Not found" if all_files.empty?

    file_paths = all_files.map { |f| f[:file] }
    timings = Timings.get_batch(project.db, file_paths)
    all_files.sort_by! { |f| -(timings[f[:file]]? || 0_i64) }
    slice_count = all_files.map { |f| f[:slice_index] }.uniq.size

    render "src/views/files.ecr"
  end

  get "/:name/:key/files/all" do |env|
    ctx = resolve_run(env)
    halt env, status_code: 404, response: "Not found" unless ctx
    name, _, project, run_id, public_key = ctx

    all_files, sort = Timings.get_all(project.db, sort: env.params.query["sort"]?)

    if env.params.query.has_key?("csv")
      env.response.content_type = "text/csv"
      env.response.headers["Content-Disposition"] = "attachment; filename=\"#{name}-timings.csv\""
      CSV.build do |csv|
        csv.row "file", "timing_ms", "flaky_count", "last_flaky_at"
        all_files.each { |e| csv.row e[:file], e[:duration_ms], e[:flaky_count], e[:flaky_at] }
      end
    else
      render "src/views/all_files.ecr"
    end
  end

  get "/:name/:key/flaky" do |env|
    ctx = resolve_run(env)
    halt env, status_code: 404, response: "Not found" unless ctx
    name, _, project, _, public_key = ctx
    file = env.params.query["file"]

    row = project.db.query_one?(
      "SELECT s.run_id, s.slice_index FROM slice_files sf " \
      "JOIN slices s ON s.id = sf.slice_id " \
      "WHERE sf.file_path = ? AND sf.flaky_attempt > 0 ORDER BY s.created_at DESC LIMIT 1",
      file, as: {Int64, Int32}
    )
    halt env, status_code: 404, response: "Not found" unless row

    env.redirect "/#{name}/#{public_key}-#{row[0]}/slices/#{row[1]}"
  end

  error 404 do |env|
    halt env, status_code: 404, response: "Not Found"
  end

  error Unauthorized do |env|
    halt env, status_code: 401, response: "401 Unauthorized"
  end
end
