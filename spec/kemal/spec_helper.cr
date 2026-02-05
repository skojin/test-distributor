ENV["KEMAL_ENV"] = "test"
ENV["TD_PROJECTS"] ||= "testapp:testkey"
ENV["TD_DATA_DIR"] ||= "#{Dir.tempdir}/test-distributor-#{Process.pid}"

require "spec"
require "kemal"
require "../../src/tests_distributor"

Kemal.config.logging = false

def request(method : String, path : String, headers : HTTP::Headers? = nil, body : String? = nil) : HTTP::Client::Response
  request = HTTP::Request.new(method.upcase, path, headers, body)
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  context = HTTP::Server::Context.new(request, response)
  handler = Kemal.config.handlers.first
  current = handler
  Kemal.config.handlers.each { |h| current.next = h; current = h }
  handler.call(context)
  response.close
  io.rewind
  HTTP::Client::Response.from_io(io, decompress: false)
end

def gzip_body(data : String) : String
  io = IO::Memory.new
  Compress::Gzip::Writer.open(io) { |gz| gz.print(data) }
  io.to_s
end

def json_headers(key = "testkey")
  HTTP::Headers{"Content-Type" => "application/json", "Authorization" => "Bearer #{key}"}
end

def gzip_headers(key = "testkey")
  HTTP::Headers{"Content-Type" => "application/json", "Content-Encoding" => "gzip", "Authorization" => "Bearer #{key}"}
end

def test_db
  Projects.project_by_name("testapp").not_nil!.db
end
