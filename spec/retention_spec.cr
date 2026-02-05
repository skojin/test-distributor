require "./spec_helper"
require "../src/lib/retention"

describe Retention do
  describe ".cleanup_db" do
    it "deletes old slices, slice_files, and orphaned runs" do
      db = setup_test_db
      SliceDistributor.distribute(db, run_id: "old-run", files: ["spec/a_spec.rb"], slice_index: 1, slice_total: 1)
      SliceDistributor.distribute(db, run_id: "new-run", files: ["spec/b_spec.rb"], slice_index: 1, slice_total: 1)

      db.exec("UPDATE runs SET created_at = '2020-01-01 00:00:00' WHERE run_key = 'old-run'")

      Retention.cleanup_db(db)

      db.query_one("SELECT COUNT(*) FROM slices", as: Int32).should eq(1)
      db.query_one("SELECT COUNT(*) FROM slice_files", as: Int32).should eq(1)
      db.query_one("SELECT COUNT(*) FROM runs", as: Int32).should eq(1)
      db.query_one("SELECT run_key FROM runs", as: String).should eq("new-run")
    end

    it "recalculates flaky_count and nullifies flaky_at after slice cleanup" do
      db = setup_test_db

      Timings.save(db, {"spec/a_spec.rb" => 100_i64})
      SliceDistributor.distribute(db, run_id: "old-run", files: ["spec/a_spec.rb"], slice_index: 1, slice_total: 1)
      SliceDistributor.distribute(db, run_id: "new-run", files: ["spec/a_spec.rb"], slice_index: 1, slice_total: 1)

      old_sid = db.query_one("SELECT s.id FROM slices s JOIN runs r ON r.id = s.run_id WHERE r.run_key = 'old-run'", as: Int64)
      new_sid = db.query_one("SELECT s.id FROM slices s JOIN runs r ON r.id = s.run_id WHERE r.run_key = 'new-run'", as: Int64)
      db.exec("UPDATE slice_files SET flaky_attempt = 1 WHERE slice_id = ?", old_sid)
      db.exec("UPDATE slice_files SET flaky_attempt = 1 WHERE slice_id = ?", new_sid)
      db.exec("UPDATE file_timings SET flaky_at = CURRENT_TIMESTAMP, flaky_count = 2 WHERE file_path = 'spec/a_spec.rb'")

      db.exec("UPDATE runs SET created_at = '2020-01-01 00:00:00' WHERE run_key = 'old-run'")

      Retention.cleanup_db(db)

      row = db.query_one("SELECT flaky_at, flaky_count FROM file_timings WHERE file_path = 'spec/a_spec.rb'", as: {String?, Int32})
      row[0].should_not be_nil
      row[1].should eq(1)
    end

    it "nullifies flaky_at when flaky_count reaches 0" do
      db = setup_test_db

      Timings.save(db, {"spec/a_spec.rb" => 100_i64})
      SliceDistributor.distribute(db, run_id: "old-run", files: ["spec/a_spec.rb"], slice_index: 1, slice_total: 1)

      old_sid = db.query_one("SELECT s.id FROM slices s JOIN runs r ON r.id = s.run_id WHERE r.run_key = 'old-run'", as: Int64)
      db.exec("UPDATE slice_files SET flaky_attempt = 1 WHERE slice_id = ?", old_sid)
      db.exec("UPDATE file_timings SET flaky_at = CURRENT_TIMESTAMP, flaky_count = 1 WHERE file_path = 'spec/a_spec.rb'")

      db.exec("UPDATE runs SET created_at = '2020-01-01 00:00:00' WHERE run_key = 'old-run'")

      Retention.cleanup_db(db)

      row = db.query_one("SELECT flaky_at, flaky_count FROM file_timings WHERE file_path = 'spec/a_spec.rb'", as: {String?, Int32})
      row[0].should be_nil
      row[1].should eq(0)
    end

    it "deletes old file_timings" do
      db = setup_test_db
      Timings.save(db, {"spec/old_spec.rb" => 1000_i64})
      Timings.save(db, {"spec/new_spec.rb" => 2000_i64})

      db.exec("UPDATE file_timings SET updated_at = '2020-01-01 00:00:00' WHERE file_path = 'spec/old_spec.rb'")

      Retention.cleanup_db(db)

      db.query_one("SELECT COUNT(*) FROM file_timings", as: Int32).should eq(1)
      db.query_one("SELECT file_path FROM file_timings", as: String).should eq("spec/new_spec.rb")
    end

    it "skips cleanup when retention is 0" do
      db = setup_test_db
      Timings.save(db, {"spec/a_spec.rb" => 1000_i64})
      db.exec("UPDATE file_timings SET updated_at = '2020-01-01 00:00:00'")

      ENV["TD_RETENTION_DAYS"] = "0"
      ENV["TD_RETENTION_TIMINGS_DAYS"] = "0"
      Retention.init_config

      Retention.cleanup_db(db)

      db.query_one("SELECT COUNT(*) FROM file_timings", as: Int32).should eq(1)
    ensure
      ENV.delete("TD_RETENTION_DAYS")
      ENV.delete("TD_RETENTION_TIMINGS_DAYS")
      Retention.init_config
    end
  end
end
