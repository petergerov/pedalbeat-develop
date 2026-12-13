# What fastlane doesn't set with an API key: the app's price (free), the content rights declaration, and the two
# in-app purchases (PedalBeat Pro, 7-day Trial) with their localizations, prices, availability and review screenshots.
# Safe to run again: what exists is left as it is (APP_STORE_SUBMISSION.md, "In-App Purchases").
#
#   Tools/fastlane-support/run-ruby.sh Tools/fastlane-support/store-setup.rb     (or: fastlane store_setup)
require_relative "asc"
require "digest"

ROOT = ASC::ROOT
APP = ASC.app
APP_ID = APP["id"]

def step(title)
  print "#{title}… "
  r = yield
  puts r || "done"
rescue => e
  puts "FAILED: #{e.message}"
end

IAPS = [
  {
    product_id: "com.pedalbeat.app.pro", reference: "PedalBeat Pro", price: "9.99",
    review_note: "Unlocks own MIDI songs, setlists, the Kit Editor, export and per-song settings for good. Open " \
                 "Settings › PedalBeat Pro, or try any of these features (e.g. Drums › Edit Kit).",
    screenshot: "marketing/iap-review/pro.png",
    loc: {
      "en-US" => ["PedalBeat Pro", "Own MIDI songs, setlists, Kit Editor, export and more"],
      "de-DE" => ["PedalBeat Pro", "Eigene MIDI-Songs, Setlists, Kit Editor, Export"]
    }
  },
  {
    product_id: "com.pedalbeat.app.trial7", reference: "PedalBeat Pro 7-day Trial", price: "0.0",
    review_note: "Free 7-day trial of PedalBeat Pro (Guideline 3.1.1). Settings › PedalBeat Pro › Try Pro Free for 7 " \
                 "Days. The sheet states the duration, what locks afterwards and the Pro price before it starts; " \
                 "nothing is charged.",
    screenshot: "marketing/iap-review/trial.png",
    loc: {
      "en-US" => ["7-day Trial", "Every Pro feature for 7 days, free, once"],
      "de-DE" => ["7-Tage-Test", "Alle Pro-Funktionen 7 Tage gratis, einmal"]
    }
  }
].freeze

def territories
  @territories ||= ASC.all("/v1/territories?limit=200").map { |t| t["id"] }
end

# --- The app ---------------------------------------------------------------------------------------------------

step("Content rights: uses third-party content (CC0 / CC BY kits, open-source models)") do
  if APP.dig("attributes", "contentRightsDeclaration") == "USES_THIRD_PARTY_CONTENT"
    "already set"
  else
    ASC.patch("/v1/apps/#{APP_ID}", { data: { type: "apps", id: APP_ID,
                                              attributes: { contentRightsDeclaration: "USES_THIRD_PARTY_CONTENT" } } })
    nil
  end
end

step("App price: free") do
  # The schedule always exists (empty at first): a price is set when it has manual prices.
  prices = begin
    ASC.get("/v1/appPriceSchedules/#{APP_ID}/manualPrices")["data"]
  rescue StandardError
    []
  end
  next "already set" unless prices.empty?
  free = ASC.all("/v1/apps/#{APP_ID}/appPricePoints?filter[territory]=USA&limit=200")
            .find { |p| p.dig("attributes", "customerPrice").to_f.zero? } or raise "no free price point"
  ASC.post("/v1/appPriceSchedules", {
    data: { type: "appPriceSchedules",
            relationships: { app: { data: { type: "apps", id: APP_ID } },
                             baseTerritory: { data: { type: "territories", id: "USA" } },
                             manualPrices: { data: [{ type: "appPrices", id: "${free}" }] } } },
    included: [{ type: "appPrices", id: "${free}", attributes: { startDate: nil },
                 relationships: { appPricePoint: { data: { type: "appPricePoints", id: free["id"] } } } }]
  })
  nil
end

step("App availability: every territory, new ones too") do
  has = begin
    ASC.get("/v1/apps/#{APP_ID}/appAvailabilityV2")["data"]
  rescue StandardError
    nil
  end
  next "already set" if has
  ids = territories
  ASC.post("/v2/appAvailabilities", {
    data: { type: "appAvailabilities", attributes: { availableInNewTerritories: true },
            relationships: { app: { data: { type: "apps", id: APP_ID } },
                             territoryAvailabilities: { data: ids.map { |t| { type: "territoryAvailabilities", id: "${#{t}}" } } } } },
    included: ids.map do |t|
      { type: "territoryAvailabilities", id: "${#{t}}", attributes: { available: true },
        relationships: { territory: { data: { type: "territories", id: t } } } }
    end
  })
  nil
end

# --- The in-app purchases --------------------------------------------------------------------------------------

existing = ASC.all("/v1/apps/#{APP_ID}/inAppPurchasesV2?limit=200")

IAPS.each do |spec|
  puts "== #{spec[:product_id]}"
  iap = existing.find { |i| i.dig("attributes", "productId") == spec[:product_id] }

  step("  create (non-consumable)") do
    next "exists (#{iap.dig('attributes', 'state')})" if iap
    iap = ASC.post("/v2/inAppPurchases", {
      data: { type: "inAppPurchases",
              attributes: { name: spec[:reference], productId: spec[:product_id],
                            inAppPurchaseType: "NON_CONSUMABLE", reviewNote: spec[:review_note], familySharable: false },
              relationships: { app: { data: { type: "apps", id: APP_ID } } } }
    })["data"]
    nil
  end
  next unless iap
  id = iap["id"]

  have = ASC.get("/v2/inAppPurchases/#{id}/inAppPurchaseLocalizations")["data"].map { |l| l.dig("attributes", "locale") }
  spec[:loc].each do |locale, (name, description)|
    step("  localization #{locale}") do
      next "exists" if have.include?(locale)
      ASC.post("/v1/inAppPurchaseLocalizations", {
        data: { type: "inAppPurchaseLocalizations", attributes: { locale: locale, name: name, description: description },
                relationships: { inAppPurchaseV2: { data: { type: "inAppPurchases", id: id } } } }
      })
      nil
    end
  end

  step("  price #{spec[:price] == '0.0' ? 'free' : "#{spec[:price]} € (base Germany)"}") do
    has = begin
      ASC.get("/v2/inAppPurchases/#{id}/iapPriceSchedule")["data"]
    rescue StandardError
      nil
    end
    next "already set" if has
    points = ASC.all("/v2/inAppPurchases/#{id}/pricePoints?filter[territory]=DEU&limit=8000")
    point = points.find { |p| p.dig("attributes", "customerPrice").to_f == spec[:price].to_f } or
            raise "no price point #{spec[:price]} in Germany"
    ASC.post("/v1/inAppPurchasePriceSchedules", {
      data: { type: "inAppPurchasePriceSchedules",
              relationships: { inAppPurchase: { data: { type: "inAppPurchases", id: id } },
                               baseTerritory: { data: { type: "territories", id: "DEU" } },
                               manualPrices: { data: [{ type: "inAppPurchasePrices", id: "${price}" }] } } },
      included: [{ type: "inAppPurchasePrices", id: "${price}", attributes: { startDate: nil },
                   relationships: { inAppPurchasePricePoint: { data: { type: "inAppPurchasePricePoints",
                                                                       id: point["id"] } } } }]
    })
    nil
  end

  step("  availability: every territory, new ones too") do
    has = begin
      ASC.get("/v2/inAppPurchases/#{id}/inAppPurchaseAvailability")["data"]
    rescue StandardError
      nil
    end
    next "already set" if has
    ASC.post("/v1/inAppPurchaseAvailabilities", {
      data: { type: "inAppPurchaseAvailabilities", attributes: { availableInNewTerritories: true },
              relationships: { inAppPurchase: { data: { type: "inAppPurchases", id: id } },
                               availableTerritories: { data: territories.map { |t| { type: "territories", id: t } } } } }
    })
    nil
  end

  step("  review screenshot #{File.basename(spec[:screenshot])}") do
    has = begin
      ASC.get("/v2/inAppPurchases/#{id}/appStoreReviewScreenshot")["data"]
    rescue StandardError
      nil
    end
    next "already there" if has
    path = File.join(ROOT, spec[:screenshot])
    bytes = File.binread(path)
    shot = ASC.post("/v1/inAppPurchaseAppStoreReviewScreenshots", {
      data: { type: "inAppPurchaseAppStoreReviewScreenshots",
              attributes: { fileName: File.basename(path), fileSize: bytes.bytesize },
              relationships: { inAppPurchaseV2: { data: { type: "inAppPurchases", id: id } } } }
    })["data"]
    shot.dig("attributes", "uploadOperations").each do |op|
      uri = URI(op["url"])
      req = Net::HTTP::Put.new(uri)
      (op["requestHeaders"] || []).each { |h| req[h["name"]] = h["value"] }
      req.body = bytes.byteslice(op["offset"], op["length"])
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.request(req) }
      raise "upload part → #{res.code}" unless res.code.to_i.between?(200, 299)
    end
    ASC.patch("/v1/inAppPurchaseAppStoreReviewScreenshots/#{shot['id']}", {
      data: { type: "inAppPurchaseAppStoreReviewScreenshots", id: shot["id"],
              attributes: { uploaded: true, sourceFileChecksum: Digest::MD5.hexdigest(bytes) } }
    })
    nil
  end
end
