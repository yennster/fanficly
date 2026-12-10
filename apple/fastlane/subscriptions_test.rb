# frozen_string_literal: true

# ruby fastlane/subscriptions_test.rb (CI runs it in the tooling job)
require "minitest/autorun"
require "tmpdir"
require "digest"
require_relative "subscriptions"

class SubscriptionsTest < Minitest::Test
  SUBS = Subscriptions
  CONFIG = File.join(__dir__, "subscriptions.json")
  STOREKIT = File.join(__dir__, "..", "CloudPlus.storekit")
  KIT_PERIODS = { "P1W" => "ONE_WEEK", "P1M" => "ONE_MONTH", "P2M" => "TWO_MONTHS",
                  "P3M" => "THREE_MONTHS", "P6M" => "SIX_MONTHS", "P1Y" => "ONE_YEAR" }.freeze

  # Answers GETs from a table of path => body (a Proc gets the params), and
  # records every call.
  class FakeClient
    attr_reader :calls

    def initialize(routes)
      @routes = routes
      @calls = []
    end

    def get(path, params = nil)
      @calls << [:get, path, params]
      route = @routes.fetch(path) { raise "unexpected GET #{path}" }
      route.respond_to?(:call) ? route.call(params) : route
    end

    def post(path, body, tries: 5)
      @calls << [:post, path, body, tries]
      case path
      when "v1/subscriptionGroups" then { "data" => { "id" => "grp1", "attributes" => {} } }
      when "v1/subscriptions" then { "data" => { "id" => "sub1", "attributes" => {} } }
      when "v1/subscriptionAppStoreReviewScreenshots"
        { "data" => { "id" => "shot1", "attributes" => { "uploadOperations" => [
          { "method" => "PUT", "url" => "https://upload.example/1", "offset" => 0, "length" => 3,
            "requestHeaders" => [{ "name" => "Content-Type", "value" => "image/png" }] },
          { "method" => "PUT", "url" => "https://upload.example/2", "offset" => 3, "length" => 100 }
        ] } } }
      else { "data" => { "id" => "x" } }
      end
    end

    def patch(path, body)
      @calls << [:patch, path, body]
      { "data" => {} }
    end

    def delete(path, params = nil, body = nil)
      @calls << [:delete, path]
      { "data" => nil }
    end

    def writes
      @calls.reject { |c| c.first == :get }
    end

    def writes_to(path)
      writes.select { |c| c[1] == path }
    end

    def write_to(path)
      writes_to(path).first
    end
  end

  def group
    { "referenceName" => "Cloud+", "localizations" => { "en-US" => { "name" => "Cloud+" } } }
  end

  def plan(overrides = {})
    {
      "productId" => "io.example.plus.monthly",
      "referenceName" => "Monthly",
      "period" => "ONE_MONTH",
      "groupLevel" => 1,
      "familySharable" => false,
      "price" => { "territory" => "USA", "customerPrice" => "3.99" },
      "reviewNote" => "Settings > Cloud+.",
      "localizations" => { "en-US" => { "name" => "Monthly", "description" => "Every color." } }
    }.merge(overrides)
  end

  def config(*plans)
    { "group" => group, "subscriptions" => plans.empty? ? [plan] : plans }
  end

  def price_points
    { "data" => [
      { "id" => "pp-299", "attributes" => { "customerPrice" => "2.99" } },
      { "id" => "pp-399", "attributes" => { "customerPrice" => "3.99" } }
    ] }
  end

  def equalizations
    { "data" => [
      { "id" => "eq-nld", "relationships" => { "territory" => { "data" => { "type" => "territories", "id" => "NLD" } } } },
      { "id" => "eq-jpn", "relationships" => { "territory" => { "data" => { "type" => "territories", "id" => "JPN" } } } }
    ] }
  end

  # Nothing on App Store Connect yet.
  def empty_routes
    {
      "v1/apps/app1/subscriptionGroups" => { "data" => [] },
      "v1/subscriptionGroups/grp1/subscriptions" => { "data" => [] },
      "v1/subscriptionGroups/grp1/subscriptionGroupLocalizations" => { "data" => [] },
      "v1/subscriptions/sub1/subscriptionLocalizations" => { "data" => [] },
      "v1/subscriptions/sub1" => { "data" => { "id" => "sub1", "relationships" => {
        "subscriptionAvailability" => { "data" => nil },
        "appStoreReviewScreenshot" => { "data" => nil }
      } } },
      "v1/subscriptions/sub1/prices" => { "data" => [] },
      "v1/subscriptions/sub1/pricePoints" => price_points,
      "v1/subscriptionPricePoints/pp-399/equalizations" => equalizations,
      "v1/territories" => { "data" => [{ "id" => "USA" }, { "id" => "NLD" }, { "id" => "JPN" }] }
    }
  end

  # The group and a monthly plan that already match `config`.
  def matching_routes
    empty_routes.merge(
      "v1/apps/app1/subscriptionGroups" => { "data" => [{ "id" => "grp1", "attributes" => { "referenceName" => "Cloud+" } }] },
      "v1/subscriptionGroups/grp1/subscriptionGroupLocalizations" => { "data" => [
        { "id" => "gl1", "attributes" => { "locale" => "en-US", "name" => "Cloud+" } }
      ] },
      "v1/subscriptionGroups/grp1/subscriptions" => { "data" => [{ "id" => "sub1", "attributes" => {
        "productId" => "io.example.plus.monthly", "name" => "Monthly", "subscriptionPeriod" => "ONE_MONTH",
        "groupLevel" => 1, "familySharable" => false, "reviewNote" => "Settings > Cloud+."
      } }] },
      "v1/subscriptions/sub1/subscriptionLocalizations" => { "data" => [
        { "id" => "loc1", "attributes" => { "locale" => "en-US", "name" => "Monthly", "description" => "Every color." } }
      ] },
      "v1/subscriptions/sub1" => { "data" => { "id" => "sub1", "relationships" => {
        "subscriptionAvailability" => { "data" => { "id" => "av1" } },
        "appStoreReviewScreenshot" => { "data" => nil }
      } } },
      "v1/subscriptionAvailabilities/av1/availableTerritories" => { "data" => [{ "id" => "USA" }, { "id" => "NLD" }] },
      "v1/subscriptions/sub1/prices" => { "data" => [
        { "id" => "p1", "attributes" => { "startDate" => nil },
          "relationships" => { "subscriptionPricePoint" => { "data" => { "id" => "pp-399" } } } }
      ], "included" => [{ "id" => "pp-399", "attributes" => { "customerPrice" => "3.99" } }] }
    )
  end

  def test_the_committed_file_is_valid_and_matches_the_storekit_file
    loaded = SUBS.load(CONFIG)
    kit_group = JSON.parse(File.read(STOREKIT))["subscriptionGroups"].first
    assert_equal kit_group["name"], loaded["group"]["referenceName"]
    assert_equal kit_group["name"], loaded["group"]["localizations"]["en-US"]["name"]
    assert_equal kit_group["subscriptions"].map { |s| s["productID"] }.sort, loaded["subscriptions"].map { |s| s["productId"] }.sort
    loaded["subscriptions"].each do |sub|
      kit = kit_group["subscriptions"].find { |s| s["productID"] == sub["productId"] }
      assert_equal KIT_PERIODS.fetch(kit["recurringSubscriptionPeriod"]), sub["period"], sub["productId"]
      assert_equal kit["groupNumber"], sub["groupLevel"], sub["productId"]
      assert_equal kit["displayPrice"], sub["price"]["customerPrice"], sub["productId"]
      assert_equal kit["familyShareable"], sub["familySharable"], sub["productId"]
      assert_equal kit["referenceName"], sub["referenceName"], sub["productId"]
      english = kit["localizations"].find { |l| l["locale"] == "en_US" }
      assert_equal english["displayName"], sub["localizations"]["en-US"]["name"]
      assert_equal english["description"], sub["localizations"]["en-US"]["description"]
    end
  end

  def test_the_app_looks_for_the_same_product_ids
    swift = File.read(File.join(__dir__, "..", "Fanficly", "Settings", "CloudPlus.swift"))
    SUBS.load(CONFIG)["subscriptions"].each do |sub|
      assert_includes swift, "\"#{sub['productId']}\""
    end
  end

  def test_load_rejects_typos_before_anything_is_sent
    Dir.mktmpdir do |dir|
      path = File.join(dir, "s.json")
      [
        config(plan("period" => "MONTHLY")),
        config(plan("groupLevel" => 0)),
        config(plan("groupLevel" => "1")),
        config(plan("familySharable" => "no")),
        config(plan("price" => { "territory" => "US", "customerPrice" => "3.99" })),
        config(plan("price" => { "territory" => "USA", "customerPrice" => "$3.99" })),
        config(plan("localizations" => {})),
        config(plan("localizations" => { "en-US" => { "name" => "x" * 36, "description" => "ok" } })),
        config(plan("localizations" => { "en-US" => { "name" => "ok", "description" => "x" * 56 } })),
        config(plan("productId" => "has spaces")),
        config(plan, plan("groupLevel" => 2)),
        config(plan, plan("productId" => "io.example.plus.yearly")),
        { "group" => { "referenceName" => "", "localizations" => { "en-US" => { "name" => "x" } } }, "subscriptions" => [plan] },
        { "group" => { "referenceName" => "Cloud+", "localizations" => {} }, "subscriptions" => [plan] },
        { "group" => group, "subscriptions" => [] }
      ].each do |bad|
        File.write(path, JSON.generate(bad))
        assert_raises(ArgumentError, bad.inspect) { SUBS.load(path) }
      end
    end
  end

  def test_creates_everything_for_a_new_group
    client = FakeClient.new(empty_routes)
    result = SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_equal %w[Cloud+ io.example.plus.monthly], result.map(&:first)

    made = client.write_to("v1/subscriptionGroups")
    assert_equal({ referenceName: "Cloud+" }, made[2][:data][:attributes])
    assert_equal({ data: { type: "apps", id: "app1" } }, made[2][:data][:relationships][:app])
    assert_equal 1, made[3], "a create isn't retried"
    group_loc = client.write_to("v1/subscriptionGroupLocalizations")
    assert_equal({ locale: "en-US", name: "Cloud+" }, group_loc[2][:data][:attributes])
    assert_equal "grp1", group_loc[2][:data][:relationships][:subscriptionGroup][:data][:id]

    sub = client.write_to("v1/subscriptions")
    attrs = sub[2][:data][:attributes]
    assert_equal "io.example.plus.monthly", attrs[:productId]
    assert_equal "ONE_MONTH", attrs[:subscriptionPeriod]
    assert_equal 1, attrs[:groupLevel]
    assert_equal false, attrs[:familySharable]
    assert_equal "grp1", sub[2][:data][:relationships][:group][:data][:id]
    assert_equal 1, sub[3]

    loc = client.write_to("v1/subscriptionLocalizations")
    assert_equal({ locale: "en-US", name: "Monthly", description: "Every color." }, loc[2][:data][:attributes])
    assert_equal "sub1", loc[2][:data][:relationships][:subscription][:data][:id]

    availability = client.write_to("v1/subscriptionAvailabilities")
    assert_equal true, availability[2][:data][:attributes][:availableInNewTerritories]
    assert_equal %w[USA NLD JPN], availability[2][:data][:relationships][:availableTerritories][:data].map { |t| t[:id] }

    prices = client.writes_to("v1/subscriptionPrices")
    assert_equal({ "USA" => "pp-399", "NLD" => "eq-nld", "JPN" => "eq-jpn" },
                 prices.to_h { |c| [c[2][:data][:relationships][:territory][:data][:id], c[2][:data][:relationships][:subscriptionPricePoint][:data][:id]] })
    prices.each do |c|
      assert_equal({ startDate: nil, preserveCurrentPrice: true }, c[2][:data][:attributes])
      assert_equal 1, c[3]
    end
    order = client.writes.map { |c| c[1] }
    assert_operator order.index("v1/subscriptionAvailabilities"), :<, order.index("v1/subscriptionPrices"),
                    "a territory takes a price only once the plan is sold there"
  end

  def test_dry_run_sends_nothing
    client = FakeClient.new(empty_routes)
    result = SUBS.sync(client, "app1", config, base_dir: __dir__, dry_run: true)
    assert_empty client.writes
    assert_includes result[0].last, "create the subscription group"
    assert_includes result[1].last, "create the one month subscription"
    assert_includes result[1].last, "set the price to 3.99 (USA) and its equivalent elsewhere"
  end

  def test_dry_run_on_an_existing_group_lists_changes_without_sending
    routes = matching_routes.merge("v1/subscriptions/sub1/prices" => { "data" => [] })
    client = FakeClient.new(routes)
    result = SUBS.sync(client, "app1", config, base_dir: __dir__, dry_run: true)
    assert_empty client.writes
    assert_equal ["set the price to 3.99 (USA) and its equivalent elsewhere"], result[1].last
  end

  def test_a_group_that_already_matches_changes_nothing
    client = FakeClient.new(matching_routes)
    result = SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_empty client.writes
    assert(result.all? { |_, changes| changes.empty? })
    find = client.calls.find { |c| c[1] == "v1/apps/app1/subscriptionGroups" }
    assert_equal "Cloud+", find[2]["filter[referenceName]"]
  end

  def test_changed_details_are_updated_in_place
    routes = matching_routes.merge(
      "v1/subscriptionGroups/grp1/subscriptionGroupLocalizations" => { "data" => [
        { "id" => "gl1", "attributes" => { "locale" => "en-US", "name" => "Old" } }
      ] },
      "v1/subscriptionGroups/grp1/subscriptions" => { "data" => [{ "id" => "sub1", "attributes" => {
        "productId" => "io.example.plus.monthly", "name" => "Old", "subscriptionPeriod" => "ONE_MONTH",
        "groupLevel" => 2, "familySharable" => false, "reviewNote" => "Settings > Cloud+."
      } }] },
      "v1/subscriptions/sub1/subscriptionLocalizations" => { "data" => [
        { "id" => "loc1", "attributes" => { "locale" => "en-US", "name" => "Monthly", "description" => "Old." } }
      ] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_equal({ name: "Cloud+" }, client.write_to("v1/subscriptionGroupLocalizations/gl1")[2][:data][:attributes])
    assert_equal({ "name" => "Monthly", "groupLevel" => 1 }, client.write_to("v1/subscriptions/sub1")[2][:data][:attributes])
    assert_equal({ name: "Monthly", description: "Every color." }, client.write_to("v1/subscriptionLocalizations/loc1")[2][:data][:attributes])
    assert_nil client.write_to("v1/subscriptionLocalizations"), "edited, not added again"
    assert_nil client.write_to("v1/subscriptions"), "no second plan made"
  end

  def test_a_new_plan_joins_the_existing_group
    yearly = plan("productId" => "io.example.plus.yearly", "referenceName" => "Yearly", "period" => "ONE_YEAR", "groupLevel" => 2,
                  "price" => { "territory" => "USA", "customerPrice" => "2.99" })
    routes = matching_routes.merge(
      "v1/subscriptionPricePoints/pp-299/equalizations" => equalizations
    )
    # The yearly plan is new, so it comes back as sub1 too; the fake keeps one set of routes per id.
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config(plan, yearly), base_dir: __dir__)
    assert_nil client.write_to("v1/subscriptionGroups")
    made = client.write_to("v1/subscriptions")
    assert_equal "io.example.plus.yearly", made[2][:data][:attributes][:productId]
    assert_equal "grp1", made[2][:data][:relationships][:group][:data][:id]
  end

  def test_a_price_change_keeps_subscribers_on_their_price_and_skips_unsold_territories
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/prices" => { "data" => [
        { "id" => "p1", "attributes" => { "startDate" => nil },
          "relationships" => { "subscriptionPricePoint" => { "data" => { "id" => "pp-299" } } } }
      ], "included" => [{ "id" => "pp-299", "attributes" => { "customerPrice" => "2.99" } }] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    prices = client.writes_to("v1/subscriptionPrices")
    assert_equal %w[USA NLD], prices.map { |c| c[2][:data][:relationships][:territory][:data][:id] }, "JPN isn't sold"
    assert(prices.all? { |c| c[2][:data][:attributes][:preserveCurrentPrice] == true })
  end

  def test_a_future_price_isnt_the_current_one
    tomorrow = (Time.now.utc + 86_400).strftime("%Y-%m-%d")
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/prices" => { "data" => [
        { "id" => "p1", "attributes" => { "startDate" => nil },
          "relationships" => { "subscriptionPricePoint" => { "data" => { "id" => "pp-399" } } } },
        { "id" => "p2", "attributes" => { "startDate" => tomorrow },
          "relationships" => { "subscriptionPricePoint" => { "data" => { "id" => "pp-299" } } } }
      ], "included" => [{ "id" => "pp-399", "attributes" => { "customerPrice" => "3.99" } },
                        { "id" => "pp-299", "attributes" => { "customerPrice" => "2.99" } }] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_empty client.writes
  end

  def test_follows_pages
    pages = [
      { "data" => [{ "id" => "pp-299", "attributes" => { "customerPrice" => "2.99" } }],
        "links" => { "next" => "https://api.appstoreconnect.apple.com/v1/subscriptions/sub1/pricePoints?cursor=2" } },
      { "data" => [{ "id" => "pp-399", "attributes" => { "customerPrice" => "3.99" } }] }
    ]
    routes = empty_routes.merge(
      "v1/subscriptions/sub1/pricePoints" => ->(_) { pages[0] },
      "https://api.appstoreconnect.apple.com/v1/subscriptions/sub1/pricePoints?cursor=2" => ->(_) { pages[1] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    points = client.calls.find { |c| c[1] == "v1/subscriptions/sub1/pricePoints" }
    assert_equal "USA", points[2]["filter[territory]"]
    usa = client.writes_to("v1/subscriptionPrices").find { |c| c[2][:data][:relationships][:territory][:data][:id] == "USA" }
    assert_equal "pp-399", usa[2][:data][:relationships][:subscriptionPricePoint][:data][:id], "found on the second page"
  end

  def test_family_sharing_is_never_turned_off
    routes = matching_routes.merge(
      "v1/subscriptionGroups/grp1/subscriptions" => { "data" => [{ "id" => "sub1", "attributes" => {
        "productId" => "io.example.plus.monthly", "name" => "Monthly", "subscriptionPeriod" => "ONE_MONTH",
        "groupLevel" => 1, "familySharable" => true, "reviewNote" => "Settings > Cloud+."
      } }] }
    )
    client = FakeClient.new(routes)
    result = SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_nil client.write_to("v1/subscriptions/sub1")
    assert(result[1].last.any? { |c| c.include?("Family Sharing") })
  end

  def test_a_price_point_that_doesnt_exist_fails_without_posting
    client = FakeClient.new(empty_routes)
    assert_raises(ArgumentError) do
      SUBS.sync(client, "app1", config(plan("price" => { "territory" => "USA", "customerPrice" => "3.95" })), base_dir: __dir__)
    end
    assert_nil client.write_to("v1/subscriptionPrices")
  end

  def test_uploads_the_review_screenshot_in_parts_and_commits_its_checksum
    Dir.mktmpdir do |dir|
      bytes = "PNGDATA".b
      File.binwrite(File.join(dir, "shot.png"), bytes)
      sent = []
      upload = ->(method, url, headers, part) { sent << [method, url, headers, part] }
      client = FakeClient.new(matching_routes)
      SUBS.sync(client, "app1", config(plan("reviewScreenshot" => "shot.png")), base_dir: dir, upload: upload)
      reserve = client.write_to("v1/subscriptionAppStoreReviewScreenshots")
      assert_equal({ fileName: "shot.png", fileSize: 7 }, reserve[2][:data][:attributes])
      assert_equal "sub1", reserve[2][:data][:relationships][:subscription][:data][:id]
      assert_equal [["PUT", "https://upload.example/1", { "Content-Type" => "image/png" }, "PNG"],
                    ["PUT", "https://upload.example/2", {}, "DATA"]], sent
      commit = client.write_to("v1/subscriptionAppStoreReviewScreenshots/shot1")
      assert_equal({ uploaded: true, sourceFileChecksum: Digest::MD5.hexdigest(bytes) }, commit[2][:data][:attributes])
    end
  end

  def test_the_same_screenshot_isnt_uploaded_again
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "shot.png"), "PNGDATA")
      routes = matching_routes.merge(
        "v1/subscriptions/sub1" => { "data" => { "id" => "sub1", "relationships" => {
          "subscriptionAvailability" => { "data" => { "id" => "av1" } },
          "appStoreReviewScreenshot" => { "data" => { "id" => "shot0" } }
        } } },
        "v1/subscriptionAppStoreReviewScreenshots/shot0" => { "data" => { "id" => "shot0",
          "attributes" => { "sourceFileChecksum" => Digest::MD5.hexdigest("PNGDATA") } } }
      )
      client = FakeClient.new(routes)
      SUBS.sync(client, "app1", config(plan("reviewScreenshot" => "shot.png")), base_dir: dir, upload: ->(*) { flunk })
      assert_empty client.writes
    end
  end

  def test_a_missing_screenshot_file_is_reported_not_fatal
    lines = []
    client = FakeClient.new(matching_routes)
    SUBS.sync(client, "app1", config(plan("reviewScreenshot" => "nope.png")), base_dir: __dir__, log: ->(l) { lines << l })
    assert(lines.any? { |l| l.include?("Missing Metadata") })
    assert_nil client.write_to("v1/subscriptionAppStoreReviewScreenshots")
  end
end
