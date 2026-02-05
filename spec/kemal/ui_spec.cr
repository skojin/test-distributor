require "./spec_helper"

describe "UI routes" do
  it "GET slices returns HTML" do
    res = request("POST", "/api/slice", json_headers, {run_id: "route-ui-1", slice_index: 1, slice_total: 2, files: ["spec/a_spec.rb", "spec/b_spec.rb"]}.to_json)
    slice_path = URI.parse(JSON.parse(res.body)["slice_url"].as_s).path

    res = request("GET", slice_path.rpartition("/")[0])
    res.status_code.should eq 200
    res.body.should contain "Slice"
  end

  it "GET slice/:index returns file list" do
    res = request("POST", "/api/slice", json_headers, {run_id: "route-ui-2", slice_index: 1, slice_total: 1, files: ["spec/ui_spec.rb"]}.to_json)
    slice_path = URI.parse(JSON.parse(res.body)["slice_url"].as_s).path

    res = request("GET", slice_path)
    res.status_code.should eq 200
    res.body.should contain "spec/ui_spec.rb"
  end

  it "GET slices works with compound key" do
    res = request("POST", "/api/slice", json_headers, {run_id: "route-ui-compound", slice_index: 1, slice_total: 2, files: ["spec/a_spec.rb", "spec/b_spec.rb"]}.to_json)
    public_key = URI.parse(JSON.parse(res.body)["slice_url"].as_s).path.split("/")[2]
    run_id = test_db.query_one("SELECT id FROM runs WHERE public_key = ?", public_key, as: Int64)

    res = request("GET", "/testapp/#{public_key}-#{run_id}/slices")
    res.status_code.should eq 200
    res.body.should contain "Slice"
  end

  it "returns 404 for invalid public_key" do
    res = request("GET", "/testapp/invalidkey/slices")
    res.status_code.should eq 404
  end

  describe "reorder" do
    it "returns 403 when TD_EDIT_ENABLED is off" do
      res = request("POST", "/api/slice", json_headers, {run_id: "edit-run-1", slice_index: 1, slice_total: 1, files: ["spec/a_spec.rb"]}.to_json)
      slice_path = URI.parse(JSON.parse(res.body)["slice_url"].as_s).path
      edit_path = slice_path + "/edit"

      res = request("GET", edit_path)
      res.status_code.should eq 403

      res = request("POST", edit_path, HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}, "_method=PUT&files=spec/a_spec.rb")
      res.status_code.should eq 403
    end

    it "reorders files when TD_EDIT_ENABLED=1" do
      ENV["TD_EDIT_ENABLED"] = "1"

      res = request("POST", "/api/slice", json_headers, {run_id: "edit-run-2", slice_index: 1, slice_total: 1, files: ["spec/a_spec.rb", "spec/b_spec.rb", "spec/c_spec.rb"]}.to_json)
      slice_path = URI.parse(JSON.parse(res.body)["slice_url"].as_s).path
      edit_path = slice_path + "/edit"

      res = request("POST", edit_path, HTTP::Headers{"Content-Type" => "application/x-www-form-urlencoded"}, "_method=PUT&files=spec/c_spec.rb%0Aspec/a_spec.rb")
      res.status_code.should eq 302

      res = request("GET", slice_path)
      body = res.body
      c_pos = body.index("spec/c_spec.rb").not_nil!
      a_pos = body.index("spec/a_spec.rb").not_nil!
      b_pos = body.index("spec/b_spec.rb").not_nil!
      (c_pos < a_pos).should be_true
      (a_pos < b_pos).should be_true
    ensure
      ENV.delete("TD_EDIT_ENABLED")
    end

    it "shows edit page with textarea" do
      ENV["TD_EDIT_ENABLED"] = "1"

      res = request("POST", "/api/slice", json_headers, {run_id: "edit-run-3", slice_index: 1, slice_total: 1, files: ["spec/x_spec.rb"]}.to_json)
      slice_path = URI.parse(JSON.parse(res.body)["slice_url"].as_s).path
      edit_path = slice_path + "/edit"

      res = request("GET", edit_path)
      res.status_code.should eq 200
      res.body.should contain "<textarea"
      res.body.should contain "spec/x_spec.rb"
    ensure
      ENV.delete("TD_EDIT_ENABLED")
    end

    it "edit not allowed via compound key" do
      ENV["TD_EDIT_ENABLED"] = "1"

      res = request("POST", "/api/slice", json_headers, {run_id: "edit-run-4", slice_index: 1, slice_total: 2, files: ["spec/a_spec.rb", "spec/b_spec.rb"]}.to_json)
      path = URI.parse(JSON.parse(res.body)["slice_url"].as_s).path
      public_key = path.split("/")[2]

      run_id = test_db.query_one("SELECT id FROM runs WHERE public_key = ?", public_key, as: Int64)

      res = request("GET", "/testapp/#{public_key}-#{run_id}/slices/1")
      res.status_code.should eq 200
      res.body.should_not contain "Edit"
    ensure
      ENV.delete("TD_EDIT_ENABLED")
    end
  end

  describe "GET /:name/:key/files/all?csv" do
    it "returns CSV with timings" do
      res = request("POST", "/api/slice", json_headers, {run_id: "csv-run-1", slice_index: 1, slice_total: 1, files: ["spec/a_spec.rb", "spec/b_spec.rb"]}.to_json)
      public_key = URI.parse(JSON.parse(res.body)["slice_url"].as_s).path.split("/")[2]

      request("POST", "/api/timings", json_headers, {timings: {"spec/a_spec.rb" => 5000, "spec/b_spec.rb" => 3000}}.to_json)

      res = request("GET", "/testapp/#{public_key}/files/all?csv")
      res.status_code.should eq 200
      res.headers["Content-Type"].should eq "text/csv"
      res.headers["Content-Disposition"].should contain "testapp-timings.csv"
      res.body.should contain "file,timing_ms,flaky_count,last_flaky_at"
      res.body.should contain "spec/a_spec.rb,5000"
      res.body.should contain "spec/b_spec.rb,3000"
    end
  end

  describe "GET /:name/:key/flaky" do
    it "redirects to flaky slice with compound key" do
      res = request("POST", "/api/slice", json_headers, {run_id: "flaky-run-1", slice_index: 1, slice_total: 1, files: ["spec/flaky_spec.rb"]}.to_json)
      public_key = URI.parse(JSON.parse(res.body)["slice_url"].as_s).path.split("/")[2]

      request("POST", "/api/timings", json_headers, {timings: {"spec/flaky_spec.rb" => 100}, run_id: "flaky-run-1", slice_index: 1, failed_files: ["spec/flaky_spec.rb"]}.to_json)
      request("POST", "/api/timings", json_headers, {timings: {"spec/flaky_spec.rb" => 100}, run_id: "flaky-run-1", slice_index: 1, failed_files: [] of String}.to_json)

      run_id = test_db.query_one("SELECT id FROM runs WHERE public_key = ?", public_key, as: Int64)

      res = request("GET", "/testapp/#{public_key}/flaky?file=spec/flaky_spec.rb")
      res.status_code.should eq 302
      res.headers["Location"].should eq "/testapp/#{public_key}-#{run_id}/slices/1"
    end

    it "returns 404 for non-flaky file" do
      res = request("POST", "/api/slice", json_headers, {run_id: "flaky-run-2", slice_index: 1, slice_total: 1, files: ["spec/ok_spec.rb"]}.to_json)
      public_key = URI.parse(JSON.parse(res.body)["slice_url"].as_s).path.split("/")[2]

      res = request("GET", "/testapp/#{public_key}/flaky?file=spec/ok_spec.rb")
      res.status_code.should eq 404
    end
  end
end
