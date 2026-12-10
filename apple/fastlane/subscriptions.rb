# frozen_string_literal: true

require "json"
require "digest"
require "bigdecimal"

# The app's auto-renewable subscriptions on App Store Connect (today the
# Fanficly Cloud+ group with a yearly and a monthly plan, RM-037), from
# fastlane/subscriptions.json. fastlane has no action for them, so this talks
# to the App Store Connect API through any client with get/post/patch/delete
# (Spaceship's in the `subscriptions` lane, a fake in subscriptions_test.rb),
# following Apple's "Offer auto-renewable subscriptions" guide.
#
# Each run makes App Store Connect match the file, and is safe to repeat:
#   - the subscription group: created if missing, with its display name per
#     locale (the name shown in the Apple Account's subscription list)
#   - each plan: created if missing; reference name, period, level in the
#     group, review note and Family Sharing kept in step (Family Sharing can't
#     be turned off again)
#   - each plan's display name and description, per locale
#   - availability: every territory, and new ones, when none is set yet (a
#     choice made in App Store Connect afterwards is left alone)
#   - the price: when the base-territory price differs, that price plus
#     Apple's equalized price in every other territory the plan is sold in,
#     starting now. People already subscribed keep the price they pay.
#   - the App Review screenshot, when the file names one; replaced only when
#     the picture changed
# It never submits anything. Apple takes a group's first subscription only
# with an app version, in App Store Connect: select it under the version's
# "In-App Purchases and Subscriptions" before submitting that version.
module Subscriptions
  PERIODS = %w[ONE_WEEK ONE_MONTH TWO_MONTHS THREE_MONTHS SIX_MONTHS ONE_YEAR].freeze
  # App Store Connect's limits for the fields this file sets.
  LIMITS = {
    "referenceName" => 64, "name" => 35, "description" => 55, "reviewNote" => 4000, "groupName" => 75
  }.freeze

  module_function

  # fastlane/subscriptions.json: { "group": {…}, "subscriptions": [ … ] },
  # checked here so a typo fails before anything reaches App Store Connect.
  def load(path)
    config = JSON.parse(File.read(path))
    raise ArgumentError, "#{path}: expected { \"group\": {...}, \"subscriptions\": [...] }" unless config.is_a?(Hash)
    group = check_group(config["group"], "#{path}: group")
    plans = config["subscriptions"]
    raise ArgumentError, "#{path}: subscriptions needs at least one plan" unless plans.is_a?(Array) && !plans.empty?
    plans = plans.each_with_index.map { |plan, i| check(plan, "#{path}: subscriptions[#{i}]") }
    %w[productId groupLevel].each do |key|
      repeated = plans.map { |p| p[key] }.tally.select { |_, n| n > 1 }.keys
      raise ArgumentError, "#{path}: two plans share the #{key} #{repeated.first}" unless repeated.empty?
    end
    { "group" => group, "subscriptions" => plans }
  end

  def check_group(group, where)
    raise ArgumentError, "#{where}: expected an object" unless group.is_a?(Hash)
    name = group["referenceName"]
    raise ArgumentError, "#{where}: referenceName is missing" unless name.is_a?(String) && !name.strip.empty?
    raise ArgumentError, "#{where}: referenceName is over #{LIMITS['referenceName']} characters" if name.length > LIMITS["referenceName"]
    locales = group["localizations"]
    raise ArgumentError, "#{where}: localizations needs at least one locale" unless locales.is_a?(Hash) && !locales.empty?
    locales.each do |locale, text|
      raise ArgumentError, "#{where}: #{locale}.name is missing" unless text.is_a?(Hash) && text["name"].is_a?(String) && !text["name"].empty?
      raise ArgumentError, "#{where}: #{locale}.name is over #{LIMITS['groupName']} characters" if text["name"].length > LIMITS["groupName"]
    end
    group
  end

  def check(plan, where)
    raise ArgumentError, "#{where}: expected an object" unless plan.is_a?(Hash)
    %w[productId referenceName period reviewNote].each do |key|
      raise ArgumentError, "#{where}: #{key} is missing" unless plan[key].is_a?(String) && !plan[key].strip.empty?
    end
    raise ArgumentError, "#{where}: productId #{plan['productId']} isn't a reverse-DNS id" unless plan["productId"].match?(/\A[A-Za-z0-9._-]+\z/)
    raise ArgumentError, "#{where}: period must be one of #{PERIODS.join(', ')}" unless PERIODS.include?(plan["period"])
    raise ArgumentError, "#{where}: groupLevel must be a whole number from 1" unless plan["groupLevel"].is_a?(Integer) && plan["groupLevel"] >= 1
    raise ArgumentError, "#{where}: familySharable must be true or false" unless [true, false].include?(plan["familySharable"])
    price = plan["price"]
    unless price.is_a?(Hash) && price["territory"].to_s.match?(/\A[A-Z]{3}\z/) && price["customerPrice"].to_s.match?(/\A\d+(\.\d+)?\z/)
      raise ArgumentError, "#{where}: price needs a territory (like USA) and a customerPrice (like \"3.99\")"
    end
    locales = plan["localizations"]
    raise ArgumentError, "#{where}: localizations needs at least one locale" unless locales.is_a?(Hash) && !locales.empty?
    locales.each do |locale, text|
      %w[name description].each do |key|
        raise ArgumentError, "#{where}: #{locale}.#{key} is missing" unless text.is_a?(Hash) && text[key].is_a?(String) && !text[key].empty?
      end
    end
    too_long = [["referenceName", plan["referenceName"]], ["reviewNote", plan["reviewNote"]]] +
               locales.flat_map { |_, t| [["name", t["name"]], ["description", t["description"]]] }
    too_long.each do |key, value|
      raise ArgumentError, "#{where}: #{key} is #{value.length} characters, over App Store Connect's #{LIMITS[key]}" if value.length > LIMITS[key]
    end
    shot = plan["reviewScreenshot"]
    raise ArgumentError, "#{where}: reviewScreenshot must be a path" unless shot.nil? || (shot.is_a?(String) && !shot.empty?)
    plan
  end

  # Makes App Store Connect match `config` (what `load` returns). `base_dir`
  # resolves screenshot paths; `upload` PUTs bytes to an upload operation
  # (Net::HTTP in the lane). Returns one [name, [what changed or would
  # change]] for the group and then each plan.
  def sync(client, app_id, config, base_dir:, upload: nil, dry_run: false, log: ->(_) {})
    noter = lambda do |name, changes|
      lambda do |text|
        changes << text
        log.call("#{name}: #{dry_run ? 'would ' : ''}#{text}")
      end
    end

    group_spec = config["group"]
    group_name = group_spec["referenceName"]
    group_changes = []
    note = noter.call(group_name, group_changes)
    group = find_group(client, app_id, group_name)
    if group.nil?
      note.call("create the subscription group")
      group_spec["localizations"].each_key { |locale| note.call("add the #{locale} group name") }
      unless dry_run
        group = data(client.post("v1/subscriptionGroups", { data: {
          type: "subscriptionGroups",
          attributes: { referenceName: group_name },
          relationships: { app: { data: { type: "apps", id: app_id } } }
        } }, tries: 1))
        sync_group_localizations(client, group["id"], group_spec, ->(_) {}, false, [])
      end
    else
      sync_group_localizations(client, group["id"], group_spec, note, dry_run)
    end
    log.call("#{group_name}: already matches") if group_changes.empty?
    results = [[group_name, group_changes]]

    existing = group ? each_page(client, "v1/subscriptionGroups/#{group['id']}/subscriptions", { "limit" => 200 }) : []
    config["subscriptions"].each do |plan|
      id = plan["productId"]
      changes = []
      note = noter.call(id, changes)
      sub = existing.find { |s| s.dig("attributes", "productId") == id }
      if sub.nil?
        note.call("create the #{plan['period'].downcase.tr('_', ' ')} subscription")
        if dry_run
          plan["localizations"].each_key { |locale| note.call("add the #{locale} name and description") }
          note.call("make it available in every territory")
          note.call("set the price to #{plan['price']['customerPrice']} (#{plan['price']['territory']}) and its equivalent elsewhere")
          note.call("upload the review screenshot") if plan["reviewScreenshot"]
          results << [id, changes]
          next
        end
        sub = data(client.post("v1/subscriptions", { data: {
          type: "subscriptions",
          attributes: {
            name: plan["referenceName"],
            productId: id,
            subscriptionPeriod: plan["period"],
            groupLevel: plan["groupLevel"],
            familySharable: plan["familySharable"],
            reviewNote: plan["reviewNote"]
          },
          relationships: { group: { data: { type: "subscriptionGroups", id: group["id"] } } }
        } }, tries: 1))
      else
        update_attributes(client, sub, plan, note, dry_run)
      end
      sub_id = sub["id"]

      sync_localizations(client, sub_id, plan, note, dry_run)
      territories = sync_availability(client, sub_id, note, dry_run)
      sync_price(client, sub_id, plan, territories, note, dry_run)
      sync_screenshot(client, sub_id, plan, base_dir, upload, note, dry_run, log)
      log.call("#{id}: already matches") if changes.empty?
      results << [id, changes]
    end
    results
  end

  def find_group(client, app_id, name)
    each_page(client, "v1/apps/#{app_id}/subscriptionGroups", { "filter[referenceName]" => name, "limit" => 200 })
      .find { |g| g.dig("attributes", "referenceName") == name }
  end

  def sync_group_localizations(client, group_id, spec, note, dry_run, existing = nil)
    existing ||= each_page(client, "v1/subscriptionGroups/#{group_id}/subscriptionGroupLocalizations", { "limit" => 200 })
    spec["localizations"].each do |locale, text|
      current = existing.find { |l| l.dig("attributes", "locale") == locale }
      next if current && current.dig("attributes", "name") == text["name"]

      note.call("#{current ? 'update' : 'add'} the #{locale} group name")
      next if dry_run
      if current
        client.patch("v1/subscriptionGroupLocalizations/#{current['id']}", { data: {
          type: "subscriptionGroupLocalizations", id: current["id"], attributes: { name: text["name"] }
        } })
      else
        client.post("v1/subscriptionGroupLocalizations", { data: {
          type: "subscriptionGroupLocalizations",
          attributes: { locale: locale, name: text["name"] },
          relationships: { subscriptionGroup: { data: { type: "subscriptionGroups", id: group_id } } }
        } }, tries: 1)
      end
    end
  end

  def update_attributes(client, sub, plan, note, dry_run)
    attrs = sub["attributes"] || {}
    wanted = {}
    wanted["name"] = plan["referenceName"] if attrs["name"] != plan["referenceName"]
    wanted["reviewNote"] = plan["reviewNote"] if attrs["reviewNote"] != plan["reviewNote"]
    wanted["subscriptionPeriod"] = plan["period"] if attrs["subscriptionPeriod"] != plan["period"]
    wanted["groupLevel"] = plan["groupLevel"] if attrs["groupLevel"] != plan["groupLevel"]
    if plan["familySharable"] && attrs["familySharable"] != true
      wanted["familySharable"] = true
    elsif !plan["familySharable"] && attrs["familySharable"] == true
      note.call("keep Family Sharing on: App Store Connect can't turn it off once it's on")
    end
    return if wanted.empty?
    note.call("update #{wanted.keys.join(', ')}")
    return if dry_run
    client.patch("v1/subscriptions/#{sub['id']}", { data: { type: "subscriptions", id: sub["id"], attributes: wanted } })
  end

  def sync_localizations(client, sub_id, plan, note, dry_run)
    existing = each_page(client, "v1/subscriptions/#{sub_id}/subscriptionLocalizations", { "limit" => 200 })
    plan["localizations"].each do |locale, text|
      current = existing.find { |l| l.dig("attributes", "locale") == locale }
      next if current && current.dig("attributes", "name") == text["name"] && current.dig("attributes", "description") == text["description"]

      note.call("#{current ? 'update' : 'add'} the #{locale} name and description")
      next if dry_run
      if current
        client.patch("v1/subscriptionLocalizations/#{current['id']}", { data: {
          type: "subscriptionLocalizations", id: current["id"],
          attributes: { name: text["name"], description: text["description"] }
        } })
      else
        client.post("v1/subscriptionLocalizations", { data: {
          type: "subscriptionLocalizations",
          attributes: { locale: locale, name: text["name"], description: text["description"] },
          relationships: { subscription: { data: { type: "subscriptions", id: sub_id } } }
        } }, tries: 1)
      end
    end
  end

  # Returns the territory ids the plan is sold in (all of them after a fresh
  # availability; nil in a dry run that would set one).
  def sync_availability(client, sub_id, note, dry_run)
    sub = data(client.get("v1/subscriptions/#{sub_id}", { "include" => "subscriptionAvailability" }))
    availability_id = sub.dig("relationships", "subscriptionAvailability", "data", "id")
    if availability_id
      sold_in = each_page(client, "v1/subscriptionAvailabilities/#{availability_id}/availableTerritories", { "limit" => 200 })
      return sold_in.map { |t| t["id"] } unless sold_in.empty?
    end

    note.call("make it available in every territory")
    return nil if dry_run
    territories = each_page(client, "v1/territories", { "limit" => 200 }).map { |t| t["id"] }
    client.post("v1/subscriptionAvailabilities", { data: {
      type: "subscriptionAvailabilities",
      attributes: { availableInNewTerritories: true },
      relationships: {
        subscription: { data: { type: "subscriptions", id: sub_id } },
        availableTerritories: { data: territories.map { |t| { type: "territories", id: t } } }
      }
    } }, tries: 1)
    territories
  end

  # A subscription has one price per territory. When the base territory's
  # differs, this sets it and Apple's equalized price everywhere else the plan
  # is sold, starting now; preserveCurrentPrice keeps people already
  # subscribed on what they pay.
  def sync_price(client, sub_id, plan, territories, note, dry_run)
    base = plan["price"]["territory"]
    wanted = BigDecimal(plan["price"]["customerPrice"])
    return if current_price(client, sub_id, base) == wanted

    note.call("set the price to #{plan['price']['customerPrice']} (#{base}) and its equivalent elsewhere")
    return if dry_run
    points = each_page(client, "v1/subscriptions/#{sub_id}/pricePoints", { "filter[territory]" => base, "limit" => 200 })
    point = points.find { |p| BigDecimal(p.dig("attributes", "customerPrice").to_s) == wanted }
    raise ArgumentError, "#{plan['productId']}: App Store Connect has no #{plan['price']['customerPrice']} price point in #{base}" unless point

    others = each_page(client, "v1/subscriptionPricePoints/#{point['id']}/equalizations", { "include" => "territory", "limit" => 200 })
    prices = [[base, point["id"]]] + others.filter_map do |p|
      territory = p.dig("relationships", "territory", "data", "id")
      [territory, p["id"]] if territory && territory != base
    end
    prices.select! { |territory, _| territories.include?(territory) } if territories
    prices.each do |territory, point_id|
      client.post("v1/subscriptionPrices", { data: {
        type: "subscriptionPrices",
        attributes: { startDate: nil, preserveCurrentPrice: true },
        relationships: {
          subscription: { data: { type: "subscriptions", id: sub_id } },
          subscriptionPricePoint: { data: { type: "subscriptionPricePoints", id: point_id } },
          territory: { data: { type: "territories", id: territory } }
        }
      } }, tries: 1)
    end
  end

  # The price in force now in `territory`, or nil with none set.
  def current_price(client, sub_id, territory)
    body = body(client.get("v1/subscriptions/#{sub_id}/prices", {
      "filter[territory]" => territory, "include" => "subscriptionPricePoint", "limit" => 200
    }))
    today = Time.now.utc.strftime("%Y-%m-%d")
    started = (body["data"] || []).select do |price|
      start = price.dig("attributes", "startDate")
      start.nil? || start <= today
    end
    now = started.max_by { |price| price.dig("attributes", "startDate").to_s }
    return nil unless now
    point_id = now.dig("relationships", "subscriptionPricePoint", "data", "id")
    point = (body["included"] || []).find { |i| i["id"] == point_id }
    price = point&.dig("attributes", "customerPrice")
    price && BigDecimal(price.to_s)
  end

  # Reserve, upload each part, commit with the MD5 (Apple's asset upload).
  def sync_screenshot(client, sub_id, plan, base_dir, upload, note, dry_run, log)
    sub = data(client.get("v1/subscriptions/#{sub_id}", { "include" => "appStoreReviewScreenshot" }))
    current_id = sub.dig("relationships", "appStoreReviewScreenshot", "data", "id")
    path = plan["reviewScreenshot"] && File.expand_path(plan["reviewScreenshot"], base_dir)
    if path.nil? || !File.exist?(path)
      unless current_id
        where = path ? "#{plan['reviewScreenshot']} isn't there" : "the file names none"
        log.call("#{plan['productId']}: no App Review screenshot yet (#{where}); App Store Connect lists the subscription as Missing Metadata until one is added")
      end
      return
    end

    bytes = File.binread(path)
    checksum = Digest::MD5.hexdigest(bytes)
    if current_id
      current = data(client.get("v1/subscriptionAppStoreReviewScreenshots/#{current_id}"))
      return if current.dig("attributes", "sourceFileChecksum") == checksum
    end
    note.call(current_id ? "replace the review screenshot" : "upload the review screenshot")
    return if dry_run
    raise ArgumentError, "No uploader to send the review screenshot with" unless upload

    client.delete("v1/subscriptionAppStoreReviewScreenshots/#{current_id}") if current_id
    reservation = data(client.post("v1/subscriptionAppStoreReviewScreenshots", { data: {
      type: "subscriptionAppStoreReviewScreenshots",
      attributes: { fileName: File.basename(path), fileSize: bytes.bytesize },
      relationships: { subscription: { data: { type: "subscriptions", id: sub_id } } }
    } }, tries: 1))
    (reservation.dig("attributes", "uploadOperations") || []).each do |op|
      headers = (op["requestHeaders"] || []).to_h { |h| [h["name"], h["value"]] }
      upload.call(op["method"] || "PUT", op["url"], headers, bytes.byteslice(op["offset"].to_i, op["length"].to_i))
    end
    client.patch("v1/subscriptionAppStoreReviewScreenshots/#{reservation['id']}", { data: {
      type: "subscriptionAppStoreReviewScreenshots", id: reservation["id"],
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
