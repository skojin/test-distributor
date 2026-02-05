require "./spec_helper"

def find_slice_id(db, run_id, slice_index)
  db.query_one("SELECT s.id FROM slices s JOIN runs r ON r.id = s.run_id WHERE r.run_key = ? AND s.slice_index = ?", run_id, slice_index, as: Int64)
end

describe Slices do
  describe ".update_results" do
    it "marks failed files" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/b_spec.rb", "spec/c_spec.rb"]
      SliceDistributor.distribute(db, run_id: "run-s1", files: files, slice_index: 1, slice_total: 1)

      Slices.update_results(db,
        run_id: "run-s1", slice_index: 1,
        failed_files: ["spec/a_spec.rb"],
        timings: {"spec/a_spec.rb" => 100_i64, "spec/b_spec.rb" => 200_i64, "spec/c_spec.rb" => 300_i64}
      )

      sid = find_slice_id(db, "run-s1", 1)
      failed = [] of String
      db.query("SELECT file_path, failed, duration_ms FROM slice_files WHERE slice_id = ?", sid) do |rs|
        rs.each do
          path = rs.read(String)
          f = rs.read(Int32)
          _dur = rs.read(Int64?)
          failed << path if f == 1
        end
      end
      failed.should eq(["spec/a_spec.rb"])
    end

    it "detects flaky files on re-run" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/b_spec.rb"]
      SliceDistributor.distribute(db, run_id: "run-s2", files: files, slice_index: 1, slice_total: 1)

      timings = {"spec/a_spec.rb" => 100_i64, "spec/b_spec.rb" => 200_i64}

      Timings.save(db, timings, failed: ["spec/a_spec.rb"])
      Slices.update_results(db,
        run_id: "run-s2", slice_index: 1,
        failed_files: ["spec/a_spec.rb"],
        timings: timings
      )

      Timings.save(db, timings)
      Slices.update_results(db,
        run_id: "run-s2", slice_index: 1,
        failed_files: [] of String,
        timings: timings
      )

      sid = find_slice_id(db, "run-s2", 1)
      flaky = {} of String => Int32
      db.query("SELECT file_path, flaky_attempt FROM slice_files WHERE slice_id = ?", sid) do |rs|
        rs.each { flaky[rs.read(String)] = rs.read(Int32) }
      end
      flaky.should eq({"spec/a_spec.rb" => 1, "spec/b_spec.rb" => 0})

      flaky_count = db.query_one("SELECT flaky_count FROM file_timings WHERE file_path = ?", "spec/a_spec.rb", as: Int32)
      flaky_count.should eq(1)
    end

    it "only updates reported files on partial retry" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/b_spec.rb", "spec/c_spec.rb"]
      SliceDistributor.distribute(db, run_id: "run-partial", files: files, slice_index: 1, slice_total: 1)

      Slices.update_results(db,
        run_id: "run-partial", slice_index: 1,
        failed_files: ["spec/a_spec.rb", "spec/b_spec.rb"],
        timings: {"spec/a_spec.rb" => 100_i64, "spec/b_spec.rb" => 200_i64, "spec/c_spec.rb" => 300_i64}
      )

      Slices.update_results(db,
        run_id: "run-partial", slice_index: 1,
        failed_files: [] of String,
        timings: {"spec/a_spec.rb" => 100_i64}
      )

      sid = find_slice_id(db, "run-partial", 1)
      results = {} of String => {failed: Int32, flaky_attempt: Int32}
      db.query("SELECT file_path, failed, flaky_attempt FROM slice_files WHERE slice_id = ?", sid) do |rs|
        rs.each do
          path = rs.read(String)
          results[path] = {failed: rs.read(Int32), flaky_attempt: rs.read(Int32)}
        end
      end

      results["spec/a_spec.rb"].should eq({failed: 0, flaky_attempt: 1})
      results["spec/b_spec.rb"].should eq({failed: 1, flaky_attempt: 0})
      results["spec/c_spec.rb"].should eq({failed: 0, flaky_attempt: 0})
    end

    it "detects flaky files when test passes then fails on re-run" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/b_spec.rb"]
      SliceDistributor.distribute(db, run_id: "run-s2b", files: files, slice_index: 1, slice_total: 1)

      timings = {"spec/a_spec.rb" => 100_i64, "spec/b_spec.rb" => 200_i64}

      Timings.save(db, timings)
      Slices.update_results(db,
        run_id: "run-s2b", slice_index: 1,
        failed_files: [] of String,
        timings: timings
      )

      Timings.save(db, timings, failed: ["spec/a_spec.rb"])
      Slices.update_results(db,
        run_id: "run-s2b", slice_index: 1,
        failed_files: ["spec/a_spec.rb"],
        timings: timings
      )

      sid = find_slice_id(db, "run-s2b", 1)
      flaky = {} of String => Int32
      db.query("SELECT file_path, flaky_attempt FROM slice_files WHERE slice_id = ?", sid) do |rs|
        rs.each { flaky[rs.read(String)] = rs.read(Int32) }
      end
      flaky.should eq({"spec/a_spec.rb" => 2, "spec/b_spec.rb" => 0})

      flaky_count = db.query_one("SELECT flaky_count FROM file_timings WHERE file_path = ?", "spec/a_spec.rb", as: Int32)
      flaky_count.should eq(1)
    end

    it "marks flaky attempt as last failed attempt for fail-fail-pass sequence" do
      db = setup_test_db
      files = ["spec/a_spec.rb"]
      SliceDistributor.distribute(db, run_id: "run-ffp", files: files, slice_index: 1, slice_total: 1)

      timings = {"spec/a_spec.rb" => 100_i64}

      Timings.save(db, timings, failed: ["spec/a_spec.rb"])
      Slices.update_results(db,
        run_id: "run-ffp", slice_index: 1,
        failed_files: ["spec/a_spec.rb"],
        timings: timings
      )

      Timings.save(db, timings, failed: ["spec/a_spec.rb"])
      Slices.update_results(db,
        run_id: "run-ffp", slice_index: 1,
        failed_files: ["spec/a_spec.rb"],
        timings: timings
      )

      Timings.save(db, timings)
      Slices.update_results(db,
        run_id: "run-ffp", slice_index: 1,
        failed_files: [] of String,
        timings: timings
      )

      sid = find_slice_id(db, "run-ffp", 1)
      flaky = db.query_one("SELECT flaky_attempt FROM slice_files WHERE slice_id = ? AND file_path = ?",
        sid, "spec/a_spec.rb", as: Int32)
      flaky.should eq(2)

      flaky_count = db.query_one("SELECT flaky_count FROM file_timings WHERE file_path = ?", "spec/a_spec.rb", as: Int32)
      flaky_count.should eq(1)
    end

    it "increments run_attempt" do
      db = setup_test_db
      files = ["spec/a_spec.rb"]
      SliceDistributor.distribute(db, run_id: "run-s3", files: files, slice_index: 1, slice_total: 1)

      Slices.update_results(db, run_id: "run-s3", slice_index: 1, failed_files: [] of String, timings: {"spec/a_spec.rb" => 50_i64})
      Slices.update_results(db, run_id: "run-s3", slice_index: 1, failed_files: [] of String, timings: {"spec/a_spec.rb" => 60_i64})

      sid = find_slice_id(db, "run-s3", 1)
      attempt = db.query_one("SELECT run_attempt FROM slices WHERE id = ?", sid, as: Int32)
      attempt.should eq(2)
    end

    it "saves duration_ms per file" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/b_spec.rb"]
      SliceDistributor.distribute(db, run_id: "run-s4", files: files, slice_index: 1, slice_total: 1)

      Slices.update_results(db,
        run_id: "run-s4", slice_index: 1,
        failed_files: [] of String,
        timings: {"spec/a_spec.rb" => 1500_i64, "spec/b_spec.rb" => 3000_i64}
      )

      sid = find_slice_id(db, "run-s4", 1)
      durations = {} of String => Int64
      db.query("SELECT file_path, duration_ms FROM slice_files WHERE slice_id = ? AND duration_ms IS NOT NULL", sid) do |rs|
        rs.each { durations[rs.read(String)] = rs.read(Int64) }
      end
      durations["spec/a_spec.rb"].should eq(1500)
      durations["spec/b_spec.rb"].should eq(3000)
    end
  end
end
