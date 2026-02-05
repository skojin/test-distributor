require "./spec_helper"

describe "POST /api/slice" do
  it "returns files for valid request" do
    payload = {run_id: "route-1", slice_index: 1, slice_total: 2, files: ["spec/a_spec.rb", "spec/b_spec.rb", "spec/c_spec.rb"]}.to_json
    res = request("POST", "/api/slice", gzip_headers, gzip_body(payload))

    res.status_code.should eq 200
    data = JSON.parse(res.body)
    data["files"].as_a.should_not be_empty
    data["estimated_ms"].as_i.should be >= 0
    data["slice_url"].as_s.should match(/\/[^\/]+\/slices\/1$/)
  end

  it "returns 401 for invalid key" do
    res = request("POST", "/api/slice", json_headers("wrongkey"), {run_id: "x", slice_index: 1, slice_total: 1, files: ["spec/a_spec.rb"]}.to_json)
    res.status_code.should eq 401
  end

  it "returns 401 for missing Authorization header" do
    headers = HTTP::Headers{"Content-Type" => "application/json"}
    res = request("POST", "/api/slice", headers, {run_id: "x", slice_index: 1, slice_total: 1, files: ["spec/a_spec.rb"]}.to_json)
    res.status_code.should eq 401
  end

  it "sets runner_url on first request only" do
    res = request("POST", "/api/slice", json_headers, {run_id: "route-runner-1", slice_index: 1, slice_total: 1, files: ["spec/a_spec.rb"], runner_url: "https://ci/job/1"}.to_json)
    res.status_code.should eq 200

    request("POST", "/api/slice", json_headers, {run_id: "route-runner-1", slice_index: 1, slice_total: 1, files: ["spec/a_spec.rb"], runner_url: "https://ci/job/2"}.to_json)

    db = Projects.db("testkey")
    url = db.query_one("SELECT s.runner_url FROM slices s JOIN runs r ON r.id = s.run_id WHERE r.run_key = 'route-runner-1' AND s.slice_index = 1", as: String?)
    url.should eq "https://ci/job/1"
  end
end

describe "POST /api/timings" do
  it "saves timings" do
    res = request("POST", "/api/timings", json_headers, {timings: {"spec/a_spec.rb" => 5000}}.to_json)
    res.status_code.should eq 200
    data = JSON.parse(res.body)
    data["status"].should eq "ok"
    data["count"].should eq 1
  end

  it "accepts gzip body" do
    res = request("POST", "/api/timings", gzip_headers, gzip_body({timings: {"spec/gzip_spec.rb" => 3000}}.to_json))
    res.status_code.should eq 200
  end

  it "does not update global timings on retry attempts" do
    path = "spec/retry_only_timing_spec.rb"
    request("POST", "/api/slice", json_headers, {
      run_id: "route-retry-1", slice_index: 1, slice_total: 1, files: [path],
    }.to_json)

    # First attempt saves global timing.
    request("POST", "/api/timings", json_headers, {
      timings: {path => 1000_i64}, run_id: "route-retry-1", slice_index: 1, failed_files: [] of String,
    }.to_json)

    # Retry attempt: should update slice state but must not overwrite global timing.
    request("POST", "/api/timings", json_headers, {
      timings: {path => 100_i64}, run_id: "route-retry-1", slice_index: 1, failed_files: [] of String,
    }.to_json)

    db = Projects.db("testkey")
    timing = db.query_one("SELECT duration_ms FROM file_timings WHERE file_path = ?", path, as: Int64)
    timing.should eq 1000_i64
  end
end
