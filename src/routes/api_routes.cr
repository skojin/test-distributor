def read_body(env) : IO
  body = env.request.body.not_nil!
  if env.request.headers["Content-Encoding"]? == "gzip"
    Compress::Gzip::Reader.new(body)
  else
    body
  end
end

def base_url(env) : String
  scheme = env.request.headers["X-Forwarded-Proto"]? || "http"
  host = env.request.headers["Host"]? || "localhost"
  "#{scheme}://#{host}"
end

def bearer_project(env) : Projects::Project
  auth = env.request.headers["Authorization"]?
  raise Unauthorized.new unless auth
  key = auth.lchop("Bearer ")
  Projects.project(key)
end

module ApiRoutes
  struct SliceRequest
    include JSON::Serializable
    property run_id : String
    property slice_index : Int32
    property slice_total : Int32
    property files : Array(String)
    property runner_url : String?
  end

  struct SliceResponse
    include JSON::Serializable
    property files : Array(String)
    property estimated_ms : Int64
    property slice_url : String

    def initialize(@files, @estimated_ms, @slice_url)
    end
  end

  struct TimingsRequest
    include JSON::Serializable
    property timings : Hash(String, Int64)
    property run_id : String?
    property slice_index : Int32?
    property failed_files : Array(String)?
  end

  post "/api/slice" do |env|
    env.response.content_type = "application/json"

    project = bearer_project(env)
    request = SliceRequest.from_json(read_body(env))
    result = SliceDistributor.distribute(project.db,
      run_id: request.run_id,
      files: request.files,
      slice_index: request.slice_index,
      slice_total: request.slice_total
    )
    if runner_url = request.runner_url
      project.db.exec(
        "UPDATE slices SET runner_url = ? WHERE run_id = ? AND slice_index = ? AND runner_url IS NULL",
        runner_url, result[:run_id], request.slice_index
      )
    end
    slice_url = "#{base_url(env)}/#{project.name}/#{result[:public_key]}/slices/#{request.slice_index}"
    SliceResponse.new(result[:files], result[:estimated_ms], slice_url).to_json
  end

  post "/api/timings" do |env|
    env.response.content_type = "application/json"

    project = bearer_project(env)
    request = TimingsRequest.from_json(read_body(env))
    failed_files = request.failed_files || [] of String

    run_attempt = nil.as(Int32?)
    if (run_id = request.run_id) && (slice_index = request.slice_index)
      run_attempt = Slices.update_results(
        project.db,
        run_id: run_id,
        slice_index: slice_index,
        failed_files: failed_files,
        timings: request.timings
      )
    end

    if run_attempt.nil? || run_attempt == 0
      Timings.save(project.db, request.timings, failed: failed_files)
    end

    {status: "ok", count: request.timings.size}.to_json
  end

  get "/health" do |env|
    env.response.content_type = "application/json"
    {status: "ok"}.to_json
  end
end
