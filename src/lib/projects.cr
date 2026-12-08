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

    parse(ENV.fetch("TD_PROJECTS", "")).each do |name, key|
      db = DB.open("sqlite3://#{dir}/#{name}.db")
      Schema.init(db)
      project = Project.new(name: name, db: db)
      @@by_key[key] = project
      @@by_name[name] = project
    end
  end

  # Parses "name:key,name:key". Raises on malformed entries and on duplicate
  # names or keys (a shared key would silently route one project into another's DB).
  def self.parse(value : String) : Array({String, String})
    entries = [] of {String, String}
    value.split(",").each do |entry|
      entry = entry.strip
      next if entry.empty?

      name, _, key = entry.partition(":")
      raise ArgumentError.new("TD_PROJECTS: expected name:api_key, got '#{name}'") if name.empty? || key.empty?

      if entries.any? { |n, _| n == name }
        raise ArgumentError.new("TD_PROJECTS: duplicate project name '#{name}'")
      end
      if dup = entries.find { |_, k| k == key }
        raise ArgumentError.new("TD_PROJECTS: projects '#{dup[0]}' and '#{name}' share the same api key")
      end

      entries << {name, key}
    end
    entries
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
