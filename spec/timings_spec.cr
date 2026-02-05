require "./spec_helper"

describe Timings do
  describe ".normalize_path" do
    it "removes leading ./" do
      Timings.normalize_path("./spec/test_spec.rb").should eq("spec/test_spec.rb")
    end

    it "keeps path without ./" do
      Timings.normalize_path("spec/test_spec.rb").should eq("spec/test_spec.rb")
    end
  end

  describe ".get_batch" do
    it "returns empty hash for empty input" do
      db = setup_test_db
      Timings.get_batch(db, [] of String).should eq({} of String => Int64)
    end

    it "returns timings for known files" do
      db = setup_test_db
      db.exec("INSERT INTO file_timings (file_path, duration_ms) VALUES (?, ?)", "spec/a_spec.rb", 5000)
      db.exec("INSERT INTO file_timings (file_path, duration_ms) VALUES (?, ?)", "spec/b_spec.rb", 3000)

      result = Timings.get_batch(db, ["spec/a_spec.rb", "spec/b_spec.rb"])
      result["spec/a_spec.rb"].should eq(5000)
      result["spec/b_spec.rb"].should eq(3000)
    end

    it "returns empty for unknown files" do
      db = setup_test_db
      result = Timings.get_batch(db, ["spec/unknown_spec.rb"])
      result.has_key?("spec/unknown_spec.rb").should be_false
    end
  end

  describe ".save" do
    it "inserts new timings" do
      db = setup_test_db
      Timings.save(db, {"spec/a_spec.rb" => 5000_i64})

      result = db.query_one("SELECT duration_ms FROM file_timings WHERE file_path = ?", "spec/a_spec.rb", as: Int64)
      result.should eq(5000)
    end

    it "applies EWMA on update" do
      db = setup_test_db
      db.exec("INSERT INTO file_timings (file_path, duration_ms) VALUES (?, ?)", "spec/a_spec.rb", 10000)

      # New value 1000, old 10000, EWMA = 0.3 * 1000 + 0.7 * 10000 = 7300
      Timings.save(db, {"spec/a_spec.rb" => 1000_i64})

      result = db.query_one("SELECT duration_ms FROM file_timings WHERE file_path = ?", "spec/a_spec.rb", as: Int64)
      result.should eq(7300)
    end

    it "normalizes paths" do
      db = setup_test_db
      Timings.save(db, {"./spec/a_spec.rb" => 5000_i64})

      result = db.query_one("SELECT duration_ms FROM file_timings WHERE file_path = ?", "spec/a_spec.rb", as: Int64)
      result.should eq(5000)
    end
  end

  describe ".get_all" do
    it "sorts by given column" do
      db = setup_test_db
      db.exec("INSERT INTO file_timings (file_path, duration_ms, updated_at) VALUES (?, ?, '2024-01-01')", "spec/b_spec.rb", 3000)
      db.exec("INSERT INTO file_timings (file_path, duration_ms, updated_at) VALUES (?, ?, '2024-01-02')", "spec/a_spec.rb", 5000)

      files, sort = Timings.get_all(db, "name")
      sort.should eq("name")
      files.map { |f| f[:file] }.should eq(["spec/a_spec.rb", "spec/b_spec.rb"])
    end

    it "falls back to timing on unknown sort" do
      db = setup_test_db
      db.exec("INSERT INTO file_timings (file_path, duration_ms, updated_at) VALUES (?, ?, '2024-01-01')", "spec/b_spec.rb", 3000)
      db.exec("INSERT INTO file_timings (file_path, duration_ms, updated_at) VALUES (?, ?, '2024-01-02')", "spec/a_spec.rb", 5000)

      files, sort = Timings.get_all(db, "invalid")
      sort.should eq("timing")
      files.map { |f| f[:file] }.should eq(["spec/a_spec.rb", "spec/b_spec.rb"])
    end
  end
end
