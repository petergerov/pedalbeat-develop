# A small App Store Connect API client for what fastlane doesn't do with an API key (in-app purchases, prices, content
# rights). The token comes from fastlane's spaceship; credentials from fastlane/.env.
require "spaceship"
require "json"
require "net/http"
require "uri"

module ASC
  ROOT = File.expand_path("../..", __dir__)

  def self.load_env
    File.readlines(File.join(ROOT, "fastlane/.env")).each do |l|
      next if l.strip.empty? || l.start_with?("#")
      k, v = l.strip.split("=", 2)
      ENV[k] ||= v
    end
  end

  def self.token
    @token ||= begin
      load_env
      Spaceship::ConnectAPI::Token.create(key_id: ENV["ASC_KEY_ID"], issuer_id: ENV["ASC_ISSUER_ID"],
                                          filepath: File.expand_path(ENV["ASC_KEY_PATH"]))
    end
    @token.refresh! if @token.expired?
    @token
  end

  def self.request(method, path, body = nil)
    uri = URI(path.start_with?("http") ? path : "https://api.appstoreconnect.apple.com#{path}")
    req = { get: Net::HTTP::Get, post: Net::HTTP::Post, patch: Net::HTTP::Patch, delete: Net::HTTP::Delete }[method].new(uri)
    req["Authorization"] = "Bearer #{token.text}"
    req["Content-Type"] = "application/json"
    req.body = JSON.generate(body) if body
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.request(req) }
    data = res.body.to_s.empty? ? {} : JSON.parse(res.body)
    unless res.code.to_i.between?(200, 299)
      errs = (data["errors"] || []).map { |e| "#{e['code']}: #{e['detail']}" }.join("; ")
      raise "#{method.upcase} #{uri.path} → #{res.code} #{errs}"
    end
    data
  end

  def self.get(path) = request(:get, path)
  def self.post(path, body) = request(:post, path, body)
  def self.patch(path, body) = request(:patch, path, body)

  # Every page of a list.
  def self.all(path)
    out = []
    url = path
    while url
      d = get(url)
      out.concat(d["data"])
      url = d.dig("links", "next")
    end
    out
  end

  def self.app
    @app ||= get("/v1/apps?filter[bundleId]=com.pedalbeat.app")["data"].first or raise "no app com.pedalbeat.app"
  end
end
