require "./spec_helper"
require "../src/lib/projects"

describe Projects do
  describe ".init" do
    it "parses PROJECTS env var and returns db by key" do
      ENV["TD_PROJECTS"] = "app1:key1,app2:key2"
      ENV["TD_DATA_DIR"] = Dir.tempdir + "/test-distributor-#{Random.rand(100000)}"
      Projects.init

      Projects.db("key1").should be_a(DB::Database)
      Projects.db("key2").should be_a(DB::Database)

      expect_raises(Unauthorized) { Projects.db("wrong") }
    ensure
      ENV.delete("TD_PROJECTS")
      ENV.delete("TD_DATA_DIR")
    end

    it "raises Unauthorized on empty PROJECTS" do
      ENV["TD_PROJECTS"] = ""
      ENV["TD_DATA_DIR"] = Dir.tempdir + "/test-distributor-#{Random.rand(100000)}"
      Projects.init

      expect_raises(Unauthorized) { Projects.db("anything") }
    ensure
      ENV.delete("TD_PROJECTS")
      ENV.delete("TD_DATA_DIR")
    end
  end
end
