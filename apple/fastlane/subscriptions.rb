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
#   - the group's and each plan's display text, written into their draft
#     version (API 4.4.1); a new version starts only when the text changed,
#     and none while one is with App Review
#   - availability: the up-front plan in every territory, and new ones, when
#     none is set yet (a choice made in App Store Connect afterwards is left
#     alone)
#   - prices: the base territory's price and Apple's equalized price in every
#     other territory the plan is sold in, for territories with no price yet
#     and, when the base price changed, for every one not at its new price.
#     People already subscribed keep their price when it rises.
#   - the App Review screenshot, when the file names one; replaced only when
#     the picture changed
# It never submits anything. Apple takes a group's first subscriptions only
# with an app version, in App Store Connect: select them under the version's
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

  # Where each kind of text lives. App Store Connect keeps a group's and a
  # plan's display text in versions (API 4.4.1): the draft version
  # (PREPARE_FOR_SUBMISSION) can change; an approved one can't, so changed text
  # starts a new version, and nothing can change while one is with App Review.
  TEXT = {
    group: {
      versions: "v1/subscriptionGroups/%s/versions", localizations: "v1/subscriptionGroupVersions/%s/localizations",
      version_type: "subscriptionGroupVersions", parent: [:subscriptionGroup, "subscriptionGroups"],
      localization_path: "v2/subscriptionGroupLocalizations", localization_type: "subscriptionGroupLocalizations",
      fields: %w[name], what: "group name"
    },
    plan: {
      versions: "v1/subscriptions/%s/versions", localizations: "v1/subscriptionVersions/%s/localizations",
      version_type: "subscriptionVersions", parent: [:subscription, "subscriptions"],
      localization_path: "v2/subscriptionLocalizations", localization_type: "subscriptionLocalizations",
      fields: %w[name description], what: "name and description"
    }
  }.freeze
  EDITABLE = "PREPARE_FOR_SUBMISSION"
  IN_REVIEW = %w[READY_FOR_REVIEW WAITING_FOR_REVIEW IN_REVIEW].freeze
  # A plan billed in full each period. (MONTHLY is a year paid by the month.)
  PLAN_TYPE = "UPFRONT"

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
      if dry_run
        group_spec["localizations"].each_key { |locale| note.call("add the #{locale} group name") }
      else
        group = data(client.post("v1/subscriptionGroups", { data: {
          type: "subscriptionGroups",
          attributes: { referenceName: group_name },
          relationships: { app: { data: { type: "apps", id: app_id } } }
        } }, tries: 1))
      end
    end
    sync_text(client, :group, group["id"], group_spec["localizations"], note, dry_run) if group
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

      sync_text(client, :plan, sub_id, plan["localizations"], note, dry_run)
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

  # Writes `wanted` ({ locale => { "name" => …, "description" => … } }) into
  # the group's or plan's draft version, starting one only when text changed.
  def sync_text(client, kind, parent_id, wanted, note, dry_run)
    spec = TEXT.fetch(kind)
    versions = each_page(client, format(spec[:versions], parent_id), { "limit" => 200 })
    draft = versions.select { |v| v.dig("attributes", "state") == EDITABLE }.max_by { |v| v.dig("attributes", "version").to_i }
    latest = versions.max_by { |v| v.dig("attributes", "version").to_i }
    shown = draft || latest
    existing = shown ? each_page(client, format(spec[:localizations], shown["id"]), { "limit" => 200 }) : []
    same = ->(current, text) { current && spec[:fields].all? { |f| current.dig("attributes", f) == text[f] } }
    pending = wanted.reject { |locale, text| same.call(existing.find { |l| l.dig("attributes", "locale") == locale }, text) }
    return if pending.empty?

    if draft.nil?
      if IN_REVIEW.include?(latest&.dig("attributes", "state"))
        note.call("wait to change the #{pending.keys.join(', ')} #{spec[:what]}: version #{latest.dig('attributes', 'version')} is with App Review")
        return
      end
      note.call(versions.empty? ? "start its first version" : "start a new version for the changed text")
      return pending.each_key { |locale| note.call("add the #{locale} #{spec[:what]}") } if dry_run

      rel, type = spec[:parent]
      draft = data(client.post("v1/#{spec[:version_type]}", { data: {
        type: spec[:version_type],
        relationships: { rel => { data: { type: type, id: parent_id } } }
      } }, tries: 1))
      existing = each_page(client, format(spec[:localizations], draft["id"]), { "limit" => 200 })
    end

    pending.each do |locale, text|
      current = existing.find { |l| l.dig("attributes", "locale") == locale }
      note.call("#{current ? 'update' : 'add'} the #{locale} #{spec[:what]}")
      next if dry_run
      attributes = spec[:fields].to_h { |f| [f.to_sym, text[f]] }
      if current
        client.patch("#{spec[:localization_path]}/#{current['id']}", { data: {
          type: spec[:localization_type], id: current["id"], attributes: attributes
        } })
      else
        client.post(spec[:localization_path], { data: {
          type: spec[:localization_type],
          attributes: { locale: locale }.merge(attributes),
          relationships: { version: { data: { type: spec[:version_type], id: draft["id"] } } }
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

  # The up-front plan's territories. Returns the territory ids the plan is sold
  # in (all of them after a fresh availability; nil in a dry run that would
  # set one).
  def sync_availability(client, sub_id, note, dry_run)
    plans = each_page(client, "v1/subscriptions/#{sub_id}/planAvailabilities", { "limit" => 200 })
    upfront = plans.find { |a| a.dig("attributes", "planType") == PLAN_TYPE }
    if upfront
      sold_in = each_page(client, "v1/subscriptionPlanAvailabilities/#{upfront['id']}/availableTerritories", { "limit" => 200 })
      return sold_in.map { |t| t["id"] } unless sold_in.empty?
    end

    note.call("make it available in every territory")
    return nil if dry_run
    territories = each_page(client, "v1/territories", { "limit" => 200 }).map { |t| t["id"] }
    linkage = territories.map { |t| { type: "territories", id: t } }
    if upfront
      client.patch("v1/subscriptionPlanAvailabilities/#{upfront['id']}/relationships/availableTerritories", { data: linkage })
    else
      client.post("v1/subscriptionPlanAvailabilities", { data: {
        type: "subscriptionPlanAvailabilities",
        attributes: { planType: PLAN_TYPE, availableInNewTerritories: true },
        relationships: {
          subscription: { data: { type: "subscriptions", id: sub_id } },
          availableTerritories: { data: linkage }
        }
      } }, tries: 1)
    end
    territories
  end

  # One price per territory: the base territory's price point and Apple's
  # equalized point everywhere else the plan is sold. A territory with no price
  # gets one; when the base price changed, every territory not yet at its new
  # point gets it, the base territory last, so a run cut short is finished by
  # the next. A price set by hand in one territory stays while the base price
  # is unchanged. People already subscribed keep what they pay when a price
  # rises (preserveCurrentPrice); a lower price reaches them at renewal.
  def sync_price(client, sub_id, plan, territories, note, dry_run)
    base = plan["price"]["territory"]
    wanted = BigDecimal(plan["price"]["customerPrice"])
    current = current_prices(client, sub_id)
    base_changed = current.dig(base, :price) != wanted

    points = each_page(client, "v1/subscriptions/#{sub_id}/pricePoints", { "filter[territory]" => base, "limit" => 200 })
    point = points.find { |p| BigDecimal(p.dig("attributes", "customerPrice").to_s) == wanted }
    raise ArgumentError, "#{plan['productId']}: App Store Connect has no #{plan['price']['customerPrice']} price point in #{base}" unless point

    equalized = each_page(client, "v1/subscriptionPricePoints/#{point['id']}/equalizations", { "include" => "territory", "limit" => 200 })
    desired = equalized.filter_map do |p|
      territory = p.dig("relationships", "territory", "data", "id")
      [territory, p] if territory && territory != base
    end
    desired << [base, point]
    desired.select! { |territory, _| territories.include?(territory) } if territories
    todo = desired.select do |territory, p|
      now = current[territory]
      now.nil? || (base_changed && now[:point] != p["id"])
    end
    return if todo.empty?

    shown = todo.size == 1 ? todo.first.first : "#{todo.size} territories"
    note.call("set the price to #{plan['price']['customerPrice']} (#{base}) and its equivalent elsewhere: #{shown}")
    return if dry_run
    todo.each do |territory, p|
      now = current[territory]
      new_price = BigDecimal(p.dig("attributes", "customerPrice").to_s)
      attributes = { startDate: nil, planType: PLAN_TYPE }
      attributes[:preserveCurrentPrice] = true if now && new_price > now[:price]
      client.post("v1/subscriptionPrices", { data: {
        type: "subscriptionPrices",
        attributes: attributes,
        relationships: {
          subscription: { data: { type: "subscriptions", id: sub_id } },
          subscriptionPricePoint: { data: { type: "subscriptionPricePoints", id: p["id"] } },
          territory: { data: { type: "territories", id: territory } }
        }
      } }, tries: 1)
    end
  end

  # { territory => { point:, price: } } for the up-front price in force now.
  def current_prices(client, sub_id)
    prices = []
    points = {}
    page = client.get("v1/subscriptions/#{sub_id}/prices", { "include" => "subscriptionPricePoint,territory", "limit" => 200 })
    while page
      b = body(page)
      prices.concat(b["data"] || [])
      (b["included"] || []).each { |i| points[i["id"]] = i if i["type"].nil? || i["type"] == "subscriptionPricePoints" }
      following = b.dig("links", "next")
      page = following && client.get(following)
    end
    today = Time.now.utc.strftime("%Y-%m-%d")
    started = prices.select do |price|
      type = price.dig("attributes", "planType")
      start = price.dig("attributes", "startDate")
      (type.nil? || type == PLAN_TYPE) && (start.nil? || start <= today)
    end
    started.group_by { |price| price.dig("relationships", "territory", "data", "id") }.each_with_object({}) do |(territory, list), now|
      next unless territory
      latest = list.max_by { |price| price.dig("attributes", "startDate").to_s }
      point_id = latest.dig("relationships", "subscriptionPricePoint", "data", "id")
      amount = points[point_id]&.dig("attributes", "customerPrice")
      now[territory] = { point: point_id, price: amount && BigDecimal(amount.to_s) }
    end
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
