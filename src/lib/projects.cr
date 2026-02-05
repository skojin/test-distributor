class Unauthorized < Exception; end

# TD_PROJECTS=name:api_key,name:api_key
# Each project gets its own SQLite DB: data/<name>.db
module Projects
  record Project, name : String, db : DB::Database

  @@by_key = {} of String => Project
  @@by_name = {} of String => Project

  def self.init
    dir = ENV.fetch("TD_DATA_DIR", "./data")
    Dir.mkdir_p(dir)

    ENV.fetch("TD_PROJECTS", "").split(",").each do |entry|
      entry = entry.strip
      next if entry.empty?

      name, key = entry.split(":", 2)
      db = DB.open("sqlite3://#{dir}/#{name}.db")
      Schema.init(db)
      project = Project.new(name: name, db: db)
      @@by_key[key] = project
      @@by_name[name] = project
    end
  end

  def self.project(key : String) : Project
    @@by_key[key]? || raise Unauthorized.new
  end

  def self.project_by_name(name : String) : Project?
    @@by_name[name]?
  end

  def self.db(key : String) : DB::Database
    project(key).db
  end

  def self.each(&)
    @@by_name.each_value { |project| yield project }
  end
end
