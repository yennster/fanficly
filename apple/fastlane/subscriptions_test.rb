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
      when "v1/subscriptionGroupVersions" then { "data" => { "id" => "gver-new" } }
      when "v1/subscriptionVersions" then { "data" => { "id" => "sver-new" } }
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
      { "id" => "eq-nld", "attributes" => { "customerPrice" => "3.99" },
        "relationships" => { "territory" => { "data" => { "type" => "territories", "id" => "NLD" } } } },
      { "id" => "eq-jpn", "attributes" => { "customerPrice" => "600" },
        "relationships" => { "territory" => { "data" => { "type" => "territories", "id" => "JPN" } } } }
    ] }
  end

  def price(id, territory, point, start = nil, plan_type = "UPFRONT")
    { "id" => id, "attributes" => { "startDate" => start, "planType" => plan_type },
      "relationships" => { "territory" => { "data" => { "id" => territory } },
                           "subscriptionPricePoint" => { "data" => { "id" => point } } } }
  end

  def point(id, amount)
    { "type" => "subscriptionPricePoints", "id" => id, "attributes" => { "customerPrice" => amount } }
  end

  # Nothing on App Store Connect yet.
  def empty_routes
    {
      "v1/apps/app1/subscriptionGroups" => { "data" => [] },
      "v1/subscriptionGroups/grp1/subscriptions" => { "data" => [] },
      "v1/subscriptionGroups/grp1/versions" => { "data" => [] },
      "v1/subscriptionGroupVersions/gver-new/localizations" => { "data" => [] },
      "v1/subscriptions/sub1/versions" => { "data" => [] },
      "v1/subscriptionVersions/sver-new/localizations" => { "data" => [] },
      "v1/subscriptions/sub1" => { "data" => { "id" => "sub1", "relationships" => {
        "appStoreReviewScreenshot" => { "data" => nil }
      } } },
      "v1/subscriptions/sub1/planAvailabilities" => { "data" => [] },
      "v1/subscriptions/sub1/prices" => { "data" => [] },
      "v1/subscriptions/sub1/pricePoints" => price_points,
      "v1/subscriptionPricePoints/pp-399/equalizations" => equalizations,
      "v1/territories" => { "data" => [{ "id" => "USA" }, { "id" => "NLD" }, { "id" => "JPN" }] }
    }
  end

  # The group and a monthly plan that already match `config`, sold in USA and
  # NLD at the equalized prices.
  def matching_routes
    empty_routes.merge(
      "v1/apps/app1/subscriptionGroups" => { "data" => [{ "id" => "grp1", "attributes" => { "referenceName" => "Cloud+" } }] },
      "v1/subscriptionGroups/grp1/versions" => { "data" => [{ "id" => "gv1", "attributes" => { "version" => 1, "state" => "APPROVED" } }] },
      "v1/subscriptionGroupVersions/gv1/localizations" => { "data" => [
        { "id" => "gl1", "attributes" => { "locale" => "en-US", "name" => "Cloud+" } }
      ] },
      "v1/subscriptionGroups/grp1/subscriptions" => { "data" => [{ "id" => "sub1", "attributes" => {
        "productId" => "io.example.plus.monthly", "name" => "Monthly", "subscriptionPeriod" => "ONE_MONTH",
        "groupLevel" => 1, "familySharable" => false, "reviewNote" => "Settings > Cloud+."
      } }] },
      "v1/subscriptions/sub1/versions" => { "data" => [{ "id" => "sv1", "attributes" => { "version" => 1, "state" => "APPROVED" } }] },
      "v1/subscriptionVersions/sv1/localizations" => { "data" => [
        { "id" => "loc1", "attributes" => { "locale" => "en-US", "name" => "Monthly", "description" => "Every color." } }
      ] },
      "v1/subscriptions/sub1/planAvailabilities" => { "data" => [{ "id" => "pa1", "attributes" => { "planType" => "UPFRONT" } }] },
      "v1/subscriptionPlanAvailabilities/pa1/availableTerritories" => { "data" => [{ "id" => "USA" }, { "id" => "NLD" }] },
      "v1/subscriptions/sub1/prices" => { "data" => [price("p1", "USA", "pp-399"), price("p2", "NLD", "eq-nld")],
                                          "included" => [point("pp-399", "3.99"), point("eq-nld", "3.99")] }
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
    group_version = client.write_to("v1/subscriptionGroupVersions")
    assert_equal({ subscriptionGroup: { data: { type: "subscriptionGroups", id: "grp1" } } }, group_version[2][:data][:relationships])
    group_loc = client.write_to("v2/subscriptionGroupLocalizations")
    assert_equal({ locale: "en-US", name: "Cloud+" }, group_loc[2][:data][:attributes])
    assert_equal({ data: { type: "subscriptionGroupVersions", id: "gver-new" } }, group_loc[2][:data][:relationships][:version])

    sub = client.write_to("v1/subscriptions")
    attrs = sub[2][:data][:attributes]
    assert_equal "io.example.plus.monthly", attrs[:productId]
    assert_equal "ONE_MONTH", attrs[:subscriptionPeriod]
    assert_equal 1, attrs[:groupLevel]
    assert_equal false, attrs[:familySharable]
    assert_equal "grp1", sub[2][:data][:relationships][:group][:data][:id]
    assert_equal 1, sub[3]

    version = client.write_to("v1/subscriptionVersions")
    assert_equal({ subscription: { data: { type: "subscriptions", id: "sub1" } } }, version[2][:data][:relationships])
    loc = client.write_to("v2/subscriptionLocalizations")
    assert_equal({ locale: "en-US", name: "Monthly", description: "Every color." }, loc[2][:data][:attributes])
    assert_equal({ data: { type: "subscriptionVersions", id: "sver-new" } }, loc[2][:data][:relationships][:version])

    availability = client.write_to("v1/subscriptionPlanAvailabilities")
    assert_equal({ planType: "UPFRONT", availableInNewTerritories: true }, availability[2][:data][:attributes])
    assert_equal "sub1", availability[2][:data][:relationships][:subscription][:data][:id]
    assert_equal %w[USA NLD JPN], availability[2][:data][:relationships][:availableTerritories][:data].map { |t| t[:id] }

    prices = client.writes_to("v1/subscriptionPrices")
    assert_equal [%w[NLD eq-nld], %w[JPN eq-jpn], %w[USA pp-399]],
                 prices.map { |c| [c[2][:data][:relationships][:territory][:data][:id], c[2][:data][:relationships][:subscriptionPricePoint][:data][:id]] },
                 "the base territory last"
    prices.each do |c|
      assert_equal({ startDate: nil, planType: "UPFRONT" }, c[2][:data][:attributes], "nobody to keep on an old price")
      assert_equal 1, c[3]
    end
    order = client.writes.map { |c| c[1] }
    assert_operator order.index("v1/subscriptionPlanAvailabilities"), :<, order.index("v1/subscriptionPrices"),
                    "a territory takes a price only once the plan is sold there"
  end

  def test_dry_run_sends_nothing
    client = FakeClient.new(empty_routes)
    result = SUBS.sync(client, "app1", config, base_dir: __dir__, dry_run: true)
    assert_empty client.writes
    assert_includes result[0].last, "create the subscription group"
    assert_includes result[0].last, "add the en-US group name"
    assert_includes result[1].last, "create the one month subscription"
    assert_includes result[1].last, "set the price to 3.99 (USA) and its equivalent elsewhere"
  end

  def test_dry_run_on_an_existing_group_lists_changes_without_sending
    routes = matching_routes.merge("v1/subscriptions/sub1/prices" => { "data" => [] })
    client = FakeClient.new(routes)
    result = SUBS.sync(client, "app1", config, base_dir: __dir__, dry_run: true)
    assert_empty client.writes
    assert_equal ["set the price to 3.99 (USA) and its equivalent elsewhere: 2 territories"], result[1].last
  end

  def test_a_group_that_already_matches_changes_nothing
    client = FakeClient.new(matching_routes)
    result = SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_empty client.writes
    assert(result.all? { |_, changes| changes.empty? })
    find = client.calls.find { |c| c[1] == "v1/apps/app1/subscriptionGroups" }
    assert_equal "Cloud+", find[2]["filter[referenceName]"]
  end

  def test_changed_text_on_an_approved_version_starts_a_new_one
    routes = matching_routes.merge(
      "v1/subscriptionGroupVersions/gv1/localizations" => { "data" => [
        { "id" => "gl1", "attributes" => { "locale" => "en-US", "name" => "Old" } }
      ] },
      "v1/subscriptionGroupVersions/gver-new/localizations" => { "data" => [
        { "id" => "gl2", "attributes" => { "locale" => "en-US", "name" => "Old" } }
      ] },
      "v1/subscriptionGroups/grp1/subscriptions" => { "data" => [{ "id" => "sub1", "attributes" => {
        "productId" => "io.example.plus.monthly", "name" => "Old", "subscriptionPeriod" => "ONE_MONTH",
        "groupLevel" => 2, "familySharable" => false, "reviewNote" => "Settings > Cloud+."
      } }] },
      "v1/subscriptionVersions/sv1/localizations" => { "data" => [
        { "id" => "loc1", "attributes" => { "locale" => "en-US", "name" => "Monthly", "description" => "Old." } }
      ] },
      "v1/subscriptionVersions/sver-new/localizations" => { "data" => [
        { "id" => "loc2", "attributes" => { "locale" => "en-US", "name" => "Monthly", "description" => "Old." } }
      ] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    refute_nil client.write_to("v1/subscriptionGroupVersions")
    assert_equal({ name: "Cloud+" }, client.write_to("v2/subscriptionGroupLocalizations/gl2")[2][:data][:attributes])
    assert_nil client.write_to("v2/subscriptionGroupLocalizations/gl1"), "the approved version stays as it was"
    assert_equal({ "name" => "Monthly", "groupLevel" => 1 }, client.write_to("v1/subscriptions/sub1")[2][:data][:attributes])
    refute_nil client.write_to("v1/subscriptionVersions")
    assert_equal({ name: "Monthly", description: "Every color." }, client.write_to("v2/subscriptionLocalizations/loc2")[2][:data][:attributes])
    assert_nil client.write_to("v2/subscriptionLocalizations"), "the copied locale is edited, not added again"
    assert_nil client.write_to("v1/subscriptions"), "no second plan made"
  end

  def test_a_draft_version_is_edited_in_place
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/versions" => { "data" => [
        { "id" => "sv1", "attributes" => { "version" => 1, "state" => "APPROVED" } },
        { "id" => "sv2", "attributes" => { "version" => 2, "state" => "PREPARE_FOR_SUBMISSION" } }
      ] },
      "v1/subscriptionVersions/sv2/localizations" => { "data" => [] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_nil client.write_to("v1/subscriptionVersions")
    loc = client.write_to("v2/subscriptionLocalizations")
    assert_equal "sv2", loc[2][:data][:relationships][:version][:data][:id]
  end

  def test_changed_text_waits_while_a_version_is_with_app_review
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/versions" => { "data" => [{ "id" => "sv1", "attributes" => { "version" => 1, "state" => "WAITING_FOR_REVIEW" } }] },
      "v1/subscriptionVersions/sv1/localizations" => { "data" => [
        { "id" => "loc1", "attributes" => { "locale" => "en-US", "name" => "Monthly", "description" => "Old." } }
      ] },
      "v1/subscriptions/sub1/prices" => { "data" => [] }
    )
    client = FakeClient.new(routes)
    result = SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_nil client.write_to("v1/subscriptionVersions")
    assert_nil client.write_to("v2/subscriptionLocalizations/loc1")
    assert(result[1].last.any? { |c| c.include?("with App Review") })
    refute_nil client.write_to("v1/subscriptionPrices"), "the other steps still run"
  end

  def test_a_new_plan_joins_the_existing_group
    yearly = plan("productId" => "io.example.plus.yearly", "referenceName" => "Yearly", "period" => "ONE_YEAR", "groupLevel" => 2)
    client = FakeClient.new(matching_routes)
    SUBS.sync(client, "app1", config(plan, yearly), base_dir: __dir__)
    assert_nil client.write_to("v1/subscriptionGroups")
    made = client.write_to("v1/subscriptions")
    assert_equal "io.example.plus.yearly", made[2][:data][:attributes][:productId]
    assert_equal "grp1", made[2][:data][:relationships][:group][:data][:id]
  end

  def test_an_availability_with_no_territories_is_filled_in_place
    routes = matching_routes.merge("v1/subscriptionPlanAvailabilities/pa1/availableTerritories" => { "data" => [] })
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_nil client.write_to("v1/subscriptionPlanAvailabilities")
    linkage = client.write_to("v1/subscriptionPlanAvailabilities/pa1/relationships/availableTerritories")
    assert_equal %w[USA NLD JPN], linkage[2][:data].map { |t| t[:id] }
    assert_equal %w[JPN], client.writes_to("v1/subscriptionPrices").map { |c| c[2][:data][:relationships][:territory][:data][:id] },
                 "only the territory with no price yet"
  end

  def test_a_monthly_commitment_plan_isnt_the_up_front_one
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/planAvailabilities" => { "data" => [{ "id" => "pa9", "attributes" => { "planType" => "MONTHLY" } }] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    refute_nil client.write_to("v1/subscriptionPlanAvailabilities")
  end

  def test_a_price_rise_keeps_subscribers_on_their_price_and_skips_unsold_territories
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/prices" => { "data" => [price("p1", "USA", "pp-299"), price("p2", "NLD", "eq-nld-old")],
                                          "included" => [point("pp-299", "2.99"), point("eq-nld-old", "2.99")] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    prices = client.writes_to("v1/subscriptionPrices")
    assert_equal %w[NLD USA], prices.map { |c| c[2][:data][:relationships][:territory][:data][:id] }, "JPN isn't sold; the base goes last"
    assert(prices.all? { |c| c[2][:data][:attributes][:preserveCurrentPrice] == true })
  end

  def test_a_price_drop_reaches_subscribers
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/prices" => { "data" => [price("p1", "USA", "pp-499"), price("p2", "NLD", "eq-nld-old")],
                                          "included" => [point("pp-499", "4.99"), point("eq-nld-old", "4.99")] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    prices = client.writes_to("v1/subscriptionPrices")
    assert_equal 2, prices.size
    assert(prices.none? { |c| c[2][:data][:attributes].key?(:preserveCurrentPrice) })
  end

  def test_a_run_cut_short_is_finished_by_the_next
    # NLD took the new price, then the run stopped before USA.
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/prices" => { "data" => [price("p1", "USA", "pp-299"), price("p2", "NLD", "eq-nld")],
                                          "included" => [point("pp-299", "2.99"), point("eq-nld", "3.99")] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_equal %w[USA], client.writes_to("v1/subscriptionPrices").map { |c| c[2][:data][:relationships][:territory][:data][:id] }
  end

  def test_a_price_set_by_hand_stays_while_the_base_is_unchanged
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/prices" => { "data" => [price("p1", "USA", "pp-399"), price("p2", "NLD", "nld-hand")],
                                          "included" => [point("pp-399", "3.99"), point("nld-hand", "2.49")] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    assert_empty client.writes
  end

  def test_a_future_price_isnt_the_current_one
    tomorrow = (Time.now.utc + 86_400).strftime("%Y-%m-%d")
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/prices" => { "data" => [price("p1", "USA", "pp-399"), price("p2", "NLD", "eq-nld"),
                                                     price("p3", "USA", "pp-299", tomorrow)],
                                          "included" => [point("pp-399", "3.99"), point("eq-nld", "3.99"), point("pp-299", "2.99")] }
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
    price_pages = [
      { "data" => [price("p1", "USA", "pp-399")], "included" => [point("pp-399", "3.99")],
        "links" => { "next" => "https://api.appstoreconnect.apple.com/v1/subscriptions/sub1/prices?cursor=2" } },
      { "data" => [price("p2", "NLD", "eq-nld")], "included" => [point("eq-nld", "3.99")] }
    ]
    routes = matching_routes.merge(
      "v1/subscriptions/sub1/pricePoints" => ->(_) { pages[0] },
      "https://api.appstoreconnect.apple.com/v1/subscriptions/sub1/pricePoints?cursor=2" => ->(_) { pages[1] },
      "v1/subscriptions/sub1/prices" => ->(_) { price_pages[0] },
      "https://api.appstoreconnect.apple.com/v1/subscriptions/sub1/prices?cursor=2" => ->(_) { price_pages[1] }
    )
    client = FakeClient.new(routes)
    SUBS.sync(client, "app1", config, base_dir: __dir__)
    points = client.calls.find { |c| c[1] == "v1/subscriptions/sub1/pricePoints" }
    assert_equal "USA", points[2]["filter[territory]"]
    assert_empty client.writes, "both pages of prices read, and the 3.99 point found on the second page"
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
