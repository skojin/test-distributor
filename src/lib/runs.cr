module Runs
  def self.exists?(db : DB::Database, public_key : String) : Bool
    !!db.query_one?("SELECT 1 FROM runs WHERE public_key = ? LIMIT 1", public_key, as: Int32)
  end
end
