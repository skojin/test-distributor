require "./spec_helper"

describe SliceDistributor do
  describe ".distribute" do
    it "distributes files evenly by timing" do
      db = setup_test_db
      db.exec("INSERT INTO file_timings (file_path, duration_ms) VALUES (?, ?)", "spec/slow_spec.rb", 60000)
      db.exec("INSERT INTO file_timings (file_path, duration_ms) VALUES (?, ?)", "spec/fast1_spec.rb", 10000)
      db.exec("INSERT INTO file_timings (file_path, duration_ms) VALUES (?, ?)", "spec/fast2_spec.rb", 10000)

      files = ["spec/slow_spec.rb", "spec/fast1_spec.rb", "spec/fast2_spec.rb"]
      slice1 = SliceDistributor.distribute(db, run_id: "run-1", files: files, slice_index: 1, slice_total: 2)
      slice2 = SliceDistributor.distribute(db, run_id: "run-1", files: files, slice_index: 2, slice_total: 2)

      # Slow file should be alone, fast files together
      slice1[:files].should eq(["spec/slow_spec.rb"])
      slice1[:estimated_ms].should eq(60000)
      slice2[:files].sort.should eq(["spec/fast1_spec.rb", "spec/fast2_spec.rb"])
      slice2[:estimated_ms].should eq(20000)
    end

    it "distributes unknown files using greedy with median estimate" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/a_spec.rb", "spec/b_spec.rb", "spec/c_spec.rb"]
      slice1 = SliceDistributor.distribute(db, run_id: "run-2", files: files, slice_index: 1, slice_total: 2)
      slice2 = SliceDistributor.distribute(db, run_id: "run-2", files: files, slice_index: 2, slice_total: 2)

      # All unknown with same estimated time → greedy distributes evenly (2+1)
      slice1[:files].should eq(["spec/a_spec.rb", "spec/c_spec.rb"])
      slice2[:files].should eq(["spec/b_spec.rb"])
    end

    it "normalizes paths" do
      db = setup_test_db
      db.exec("INSERT INTO file_timings (file_path, duration_ms) VALUES (?, ?)", "spec/a_spec.rb", 5000)

      files = ["./spec/a_spec.rb"]
      result = SliceDistributor.distribute(db, run_id: "run-3", files: files, slice_index: 1, slice_total: 1)

      result[:files].should eq(["spec/a_spec.rb"])
      result[:estimated_ms].should eq(5000)
    end

    it "returns cached assignment on rerun" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/b_spec.rb"]

      # First run
      result1 = SliceDistributor.distribute(db, run_id: "run-5", files: files, slice_index: 1, slice_total: 2)

      # Second run with same run_id - should return cached
      result2 = SliceDistributor.distribute(db, run_id: "run-5", files: files, slice_index: 1, slice_total: 2)

      result1[:files].should eq(result2[:files])
      result1[:estimated_ms].should eq(result2[:estimated_ms])
    end

    it "returns a public_key" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/b_spec.rb"]

      result = SliceDistributor.distribute(db, run_id: "run-6", files: files, slice_index: 1, slice_total: 2)

      result[:public_key].should_not be_empty
      result[:public_key].size.should eq(16)
    end

    it "returns a slice_id matching the DB row" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/b_spec.rb"]

      result = SliceDistributor.distribute(db, run_id: "run-6b", files: files, slice_index: 1, slice_total: 2)

      result[:slice_id].should be > 0
      row = db.query_one?("SELECT s.id FROM slices s JOIN runs r ON r.id = s.run_id WHERE r.run_key = 'run-6b' AND s.slice_index = 1", as: Int64)
      row.should eq result[:slice_id]
    end

    it "returns different slice_ids for different slices of same run" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/b_spec.rb", "spec/c_spec.rb"]

      slice1 = SliceDistributor.distribute(db, run_id: "run-6c", files: files, slice_index: 1, slice_total: 2)
      slice2 = SliceDistributor.distribute(db, run_id: "run-6c", files: files, slice_index: 2, slice_total: 2)

      slice1[:slice_id].should_not eq slice2[:slice_id]
    end

    it "returns same public_key for all slices of one run" do
      db = setup_test_db
      files = ["spec/a_spec.rb", "spec/b_spec.rb", "spec/c_spec.rb"]

      slice1 = SliceDistributor.distribute(db, run_id: "run-7", files: files, slice_index: 1, slice_total: 2)
      slice2 = SliceDistributor.distribute(db, run_id: "run-7", files: files, slice_index: 2, slice_total: 2)

      slice1[:public_key].should eq(slice2[:public_key])
    end
  end
end
