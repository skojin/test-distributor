require "kemal"
require "db"
require "sqlite3"
require "json"
require "compress/gzip"
require "csv"
require "./lib/schema"
require "./lib/timings"
require "./lib/slice_distributor"
require "./lib/runs"
require "./lib/slices"
require "./lib/projects"
require "./lib/retention"
require "./routes/api_routes"
require "./routes/ui_routes"

use Kemal::OverrideMethodHandler::INSTANCE

Projects.init
Retention.init

Kemal.config.port = ENV.fetch("PORT", "3000").to_i
Kemal.run
