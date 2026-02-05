require "./spec_helper"

describe "GET /health" do
  it "returns ok" do
    res = request("GET", "/health")
    res.status_code.should eq 200
    JSON.parse(res.body)["status"].should eq "ok"
  end
end
