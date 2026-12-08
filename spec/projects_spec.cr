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

  describe ".parse" do
    it "parses name:key pairs, ignoring blanks" do
      Projects.parse(" app1:key1, ,app2:k:2 ").should eq([{"app1", "key1"}, {"app2", "k:2"}])
    end

    it "raises on duplicate api key" do
      expect_raises(ArgumentError, "projects 'app1' and 'app2' share the same api key") do
        Projects.parse("app1:same,app2:same")
      end
    end

    it "raises on duplicate project name" do
      expect_raises(ArgumentError, "duplicate project name 'app1'") do
        Projects.parse("app1:key1,app1:key2")
      end
    end

    it "raises on entry without key" do
      expect_raises(ArgumentError, "expected name:api_key") { Projects.parse("app1") }
      expect_raises(ArgumentError, "expected name:api_key") { Projects.parse(":key1") }
    end
  end
end
