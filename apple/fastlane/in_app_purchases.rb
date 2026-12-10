# frozen_string_literal: true

require "json"
require "digest"
require "bigdecimal"

# The app's in-app purchases on App Store Connect (today one: Fanficly
# Supporter, RM-037), from fastlane/in_app_purchases.json. fastlane has no
# action for them, so this talks to the App Store Connect API through any
# client with get/post/patch/delete (Spaceship's in the `in_app_purchases`
# lane, a fake in in_app_purchases_test.rb), following Apple's "Managing
# In-App Purchases" guide (API 4.4.1, version-based metadata).
#
# Each run makes App Store Connect match the file, and is safe to repeat:
#   - the purchase: created if missing; reference name, review note and
#     Family Sharing kept in step (Family Sharing can't be turned off again)
#   - its draft version's display names and descriptions, per locale
#   - the price: one base-territory price, which Apple carries to every other
#     territory; set only when it differs
#   - availability: every territory, and new ones, when none is set yet (a
#     choice made in App Store Connect afterwards is left alone)
#   - the App Review screenshot, when the file names one; replaced only when
#     the picture changed
# It never submits anything. Apple takes the first purchase only with an app
# version, in App Store Connect: select it under the version's "In-App
# Purchases and Subscriptions" before submitting that version.
module InAppPurchases
  TYPES = %w[CONSUMABLE NON_CONSUMABLE NON_RENEWING_SUBSCRIPTION].freeze
  # App Store Connect's limits for the fields this file sets.
  LIMITS = { "referenceName" => 64, "name" => 30, "description" => 45, "reviewNote" => 4000 }.freeze
  # The one version state whose metadata can still change. A rejected
  # version can't: the fix goes in a new version.
  EDITABLE = "PREPARE_FOR_SUBMISSION"
  # A new version can't start while one of these is with App Review.
  IN_REVIEW = %w[READY_FOR_REVIEW WAITING_FOR_REVIEW IN_REVIEW].freeze

  module_function

  # fastlane/in_app_purchases.json: { "products": [ … ] }, checked here so a
  # typo fails before anything reaches App Store Connect.
  def load(path)
    config = JSON.parse(File.read(path))
    products = config.is_a?(Hash) && config["products"]
    raise ArgumentError, "#{path}: expected { \"products\": [...] }" unless products.is_a?(Array) && !products.empty?
    products.each_with_index.map { |product, i| check(product, "#{path}: products[#{i}]") }
  end

  def check(product, where)
    raise ArgumentError, "#{where}: expected an object" unless product.is_a?(Hash)
    %w[productId referenceName type reviewNote].each do |key|
      raise ArgumentError, "#{where}: #{key} is missing" unless product[key].is_a?(String) && !product[key].strip.empty?
    end
    raise ArgumentError, "#{where}: productId #{product['productId']} isn't a reverse-DNS id" unless product["productId"].match?(/\A[A-Za-z0-9._-]+\z/)
    raise ArgumentError, "#{where}: type must be one of #{TYPES.join(', ')}" unless TYPES.include?(product["type"])
    raise ArgumentError, "#{where}: familySharable must be true or false" unless [true, false].include?(product["familySharable"])
    price = product["price"]
    unless price.is_a?(Hash) && price["territory"].to_s.match?(/\A[A-Z]{3}\z/) && price["customerPrice"].to_s.match?(/\A\d+(\.\d+)?\z/)
      raise ArgumentError, "#{where}: price needs a territory (like USA) and a customerPrice (like \"4.99\")"
    end
    locales = product["localizations"]
    raise ArgumentError, "#{where}: localizations needs at least one locale" unless locales.is_a?(Hash) && !locales.empty?
    locales.each do |locale, text|
      %w[name description].each do |key|
        raise ArgumentError, "#{where}: #{locale}.#{key} is missing" unless text.is_a?(Hash) && text[key].is_a?(String) && !text[key].empty?
      end
    end
    too_long = [["referenceName", product["referenceName"]], ["reviewNote", product["reviewNote"]]] +
               locales.flat_map { |_, t| [["name", t["name"]], ["description", t["description"]]] }
    too_long.each do |key, value|
      raise ArgumentError, "#{where}: #{key} is #{value.length} characters, over App Store Connect's #{LIMITS[key]}" if value.length > LIMITS[key]
    end
    shot = product["reviewScreenshot"]
    raise ArgumentError, "#{where}: reviewScreenshot must be a path" unless shot.nil? || (shot.is_a?(String) && !shot.empty?)
    product
  end

  # Makes App Store Connect match `products`. `base_dir` resolves screenshot
  # paths; `upload` PUTs bytes to an upload operation (Net::HTTP in the lane).
  # Returns one [productId, [what changed or would change]] per product.
  def sync(client, app_id, products, base_dir:, upload: nil, dry_run: false, log: ->(_) {})
    products.map do |product|
      id = product["productId"]
      changes = []
      note = lambda do |text|
        changes << text
        log.call("#{id}: #{dry_run ? 'would ' : ''}#{text}")
      end

      iap = find(client, app_id, id)
      if iap.nil?
        note.call("create the #{product['type'].downcase.tr('_', '-')} purchase")
        if dry_run
          note.call("set the price to #{product['price']['customerPrice']} (#{product['price']['territory']})")
          note.call("make it available in every territory")
          product["localizations"].each_key { |locale| note.call("add the #{locale} name and description") }
          note.call("upload the review screenshot") if product["reviewScreenshot"]
          next [id, changes]
        end
        iap = create(client, app_id, product)
      else
        update_attributes(client, iap, product, note, dry_run)
      end
      iap_id = iap["id"]

      sync_localizations(client, iap_id, product, note, dry_run)
      sync_price(client, iap_id, product, note, dry_run)
      sync_availability(client, iap_id, note, dry_run)
      sync_screenshot(client, iap_id, product, base_dir, upload, note, dry_run, log)
      log.call("#{id}: already matches") if changes.empty?
      [id, changes]
    end
  end

  def find(client, app_id, product_id)
    each_page(client, "v1/apps/#{app_id}/inAppPurchasesV2", { "filter[productId]" => product_id, "limit" => 200 })
      .find { |iap| iap.dig("attributes", "productId") == product_id }
  end

  def create(client, app_id, product)
    data(client.post("v2/inAppPurchases", { data: {
      type: "inAppPurchases",
      attributes: {
        name: product["referenceName"],
        productId: product["productId"],
        inAppPurchaseType: product["type"],
        reviewNote: product["reviewNote"],
        familySharable: product["familySharable"]
      },
      relationships: { app: { data: { type: "apps", id: app_id } } }
    } }, tries: 1))
  end

  def update_attributes(client, iap, product, note, dry_run)
    attrs = iap["attributes"] || {}
    wanted = {}
    wanted["name"] = product["referenceName"] if attrs["name"] != product["referenceName"]
    wanted["reviewNote"] = product["reviewNote"] if attrs["reviewNote"] != product["reviewNote"]
    if product["familySharable"] && attrs["familySharable"] != true
      wanted["familySharable"] = true
    elsif !product["familySharable"] && attrs["familySharable"] == true
      note.call("keep Family Sharing on: App Store Connect can't turn it off once it's on")
    end
    return if wanted.empty?
    note.call("update #{wanted.keys.join(', ')}")
    return if dry_run
    client.patch("v2/inAppPurchases/#{iap['id']}", { data: { type: "inAppPurchases", id: iap["id"], attributes: wanted } })
  end

  # The display name and description live on the draft version. With no
  # editable version, one is made only when the text actually changed.
  def sync_localizations(client, iap_id, product, note, dry_run)
    versions = each_page(client, "v2/inAppPurchases/#{iap_id}/versions", { "limit" => 200 })
    draft = versions.select { |v| v.dig("attributes", "state") == EDITABLE }.max_by { |v| v.dig("attributes", "version").to_i }
    latest = versions.max_by { |v| v.dig("attributes", "version").to_i }
    existing = (draft || latest) ? localizations(client, (draft || latest)["id"]) : []
    pending = product["localizations"].reject do |locale, text|
      current = existing.find { |l| l.dig("attributes", "locale") == locale }
      current && current.dig("attributes", "name") == text["name"] && current.dig("attributes", "description") == text["description"]
    end
    return if pending.empty?

    if draft.nil?
      if IN_REVIEW.include?(latest&.dig("attributes", "state"))
        note.call("wait to change the #{pending.keys.join(', ')} text: version #{latest.dig('attributes', 'version')} is with App Review")
        return
      end
      note.call(versions.empty? ? "start its first version" : "start a new version for the changed text")
      return if dry_run
      draft = data(client.post("v1/inAppPurchaseVersions", { data: {
        type: "inAppPurchaseVersions",
        relationships: { inAppPurchase: { data: { type: "inAppPurchases", id: iap_id } } }
      } }, tries: 1))
      existing = localizations(client, draft["id"])
    end

    pending.each do |locale, text|
      current = existing.find { |l| l.dig("attributes", "locale") == locale }
      note.call("#{current ? 'update' : 'add'} the #{locale} name and description")
      next if dry_run
      if current
        client.patch("v2/inAppPurchaseLocalizations/#{current['id']}", { data: {
          type: "inAppPurchaseLocalizations", id: current["id"],
          attributes: { name: text["name"], description: text["description"] }
        } })
      else
        client.post("v2/inAppPurchaseLocalizations", { data: {
          type: "inAppPurchaseLocalizations",
          attributes: { locale: locale, name: text["name"], description: text["description"] },
          relationships: { version: { data: { type: "inAppPurchaseVersions", id: draft["id"] } } }
        } }, tries: 1)
      end
    end
  end

  def localizations(client, version_id)
    each_page(client, "v1/inAppPurchaseVersions/#{version_id}/localizations", { "limit" => 200 })
  end

  # One base-territory price with no start date; Apple sets the other
  # territories from it.
  def sync_price(client, iap_id, product, note, dry_run)
    territory = product["price"]["territory"]
    wanted = BigDecimal(product["price"]["customerPrice"])
    return if current_price(client, iap_id, territory) == wanted

    note.call("set the price to #{product['price']['customerPrice']} (#{territory})")
    return if dry_run
    points = each_page(client, "v2/inAppPurchases/#{iap_id}/pricePoints", { "filter[territory]" => territory, "limit" => 200 })
    point = points.find { |p| BigDecimal(p.dig("attributes", "customerPrice").to_s) == wanted }
    raise ArgumentError, "#{product['productId']}: App Store Connect has no #{product['price']['customerPrice']} price point in #{territory}" unless point

    client.post("v1/inAppPurchasePriceSchedules", { data: {
      type: "inAppPurchasePriceSchedules",
      relationships: {
        inAppPurchase: { data: { type: "inAppPurchases", id: iap_id } },
        baseTerritory: { data: { type: "territories", id: territory } },
        manualPrices: { data: [{ type: "inAppPurchasePrices", id: "${price}" }] }
      }
    }, included: [{
      type: "inAppPurchasePrices", id: "${price}",
      attributes: { startDate: nil },
      relationships: {
        inAppPurchaseV2: { data: { type: "inAppPurchases", id: iap_id } },
        inAppPurchasePricePoint: { data: { type: "inAppPurchasePricePoints", id: point["id"] } }
      }
    }] }, tries: 1)
  end

  # The price in force now in `territory`, or nil with none set.
  def current_price(client, iap_id, territory)
    iap = data(client.get("v2/inAppPurchases/#{iap_id}", { "include" => "iapPriceSchedule" }))
    return nil if iap.dig("relationships", "iapPriceSchedule", "data").nil?

    body = body(client.get("v1/inAppPurchasePriceSchedules/#{iap_id}/manualPrices", {
      "filter[territory]" => territory, "include" => "inAppPurchasePricePoint", "limit" => 200
    }))
    today = Time.now.utc.strftime("%Y-%m-%d")
    started = (body["data"] || []).select do |price|
      start = price.dig("attributes", "startDate")
      start.nil? || start <= today
    end
    now = started.max_by { |price| price.dig("attributes", "startDate").to_s }
    return nil unless now
    point_id = now.dig("relationships", "inAppPurchasePricePoint", "data", "id")
    point = (body["included"] || []).find { |i| i["id"] == point_id }
    price = point&.dig("attributes", "customerPrice")
    price && BigDecimal(price.to_s)
  end

  def sync_availability(client, iap_id, note, dry_run)
    iap = data(client.get("v2/inAppPurchases/#{iap_id}", { "include" => "inAppPurchaseAvailability" }))
    availability_id = iap.dig("relationships", "inAppPurchaseAvailability", "data", "id")
    # A placeholder availability with no territories counts as none set.
    if availability_id
      sold_in = body(client.get("v1/inAppPurchaseAvailabilities/#{availability_id}/availableTerritories", { "limit" => 1 }))
      return unless (sold_in["data"] || []).empty?
    end

    note.call("make it available in every territory")
    return if dry_run
    territories = each_page(client, "v1/territories", { "limit" => 200 }).map { |t| { type: "territories", id: t["id"] } }
    client.post("v1/inAppPurchaseAvailabilities", { data: {
      type: "inAppPurchaseAvailabilities",
      attributes: { availableInNewTerritories: true },
      relationships: {
        inAppPurchase: { data: { type: "inAppPurchases", id: iap_id } },
        availableTerritories: { data: territories }
      }
    } }, tries: 1)
  end

  # Reserve, upload each part, commit with the MD5 (Apple's asset upload).
  def sync_screenshot(client, iap_id, product, base_dir, upload, note, dry_run, log)
    iap = data(client.get("v2/inAppPurchases/#{iap_id}", { "include" => "appStoreReviewScreenshot" }))
    current_id = iap.dig("relationships", "appStoreReviewScreenshot", "data", "id")
    path = product["reviewScreenshot"] && File.expand_path(product["reviewScreenshot"], base_dir)
    if path.nil? || !File.exist?(path)
      unless current_id
        where = path ? "#{product['reviewScreenshot']} isn't there" : "the file names none"
        log.call("#{product['productId']}: no App Review screenshot yet (#{where}); App Store Connect lists the purchase as Missing Metadata until one is added")
      end
      return
    end

    bytes = File.binread(path)
    checksum = Digest::MD5.hexdigest(bytes)
    if current_id
      current = data(client.get("v1/inAppPurchaseAppStoreReviewScreenshots/#{current_id}"))
      return if current.dig("attributes", "sourceFileChecksum") == checksum
    end
    note.call(current_id ? "replace the review screenshot" : "upload the review screenshot")
    return if dry_run
    raise ArgumentError, "No uploader to send the review screenshot with" unless upload

    client.delete("v1/inAppPurchaseAppStoreReviewScreenshots/#{current_id}") if current_id
    reservation = data(client.post("v1/inAppPurchaseAppStoreReviewScreenshots", { data: {
      type: "inAppPurchaseAppStoreReviewScreenshots",
      attributes: { fileName: File.basename(path), fileSize: bytes.bytesize },
      relationships: { inAppPurchaseV2: { data: { type: "inAppPurchases", id: iap_id } } }
    } }, tries: 1))
    (reservation.dig("attributes", "uploadOperations") || []).each do |op|
      headers = (op["requestHeaders"] || []).to_h { |h| [h["name"], h["value"]] }
      upload.call(op["method"] || "PUT", op["url"], headers, bytes.byteslice(op["offset"].to_i, op["length"].to_i))
    end
    client.patch("v1/inAppPurchaseAppStoreReviewScreenshots/#{reservation['id']}", { data: {
      type: "inAppPurchaseAppStoreReviewScreenshots", id: reservation["id"],
      attributes: { uploaded: true, sourceFileChecksum: checksum }
    } })
  end

  def each_page(client, path, params)
    found = []
    page = client.get(path, params)
    while page
      b = body(page)
      found.concat(b["data"] || [])
      following = b.dig("links", "next")
      page = following && client.get(following)
    end
    found
  end

  def body(response)
    response.respond_to?(:body) ? response.body : response
  end

  def data(response)
    body(response)["data"]
  end
end
