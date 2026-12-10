# frozen_string_literal: true

# ruby fastlane/in_app_purchases_test.rb (CI runs it in the tooling job)
require "minitest/autorun"
require "tmpdir"
require "digest"
require_relative "in_app_purchases"

class InAppPurchasesTest < Minitest::Test
  IAP = InAppPurchases
  CONFIG = File.join(__dir__, "in_app_purchases.json")
  STOREKIT = File.join(__dir__, "..", "Supporter.storekit")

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
      when "v2/inAppPurchases" then { "data" => { "id" => "iap1", "attributes" => {} } }
      when "v1/inAppPurchaseVersions" then { "data" => { "id" => "ver-new" } }
      when "v1/inAppPurchaseAppStoreReviewScreenshots"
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

    def write_to(path)
      writes.find { |c| c[1] == path }
    end
  end

  def product(overrides = {})
    {
      "productId" => "io.example.supporter",
      "referenceName" => "Supporter",
      "type" => "NON_CONSUMABLE",
      "familySharable" => true,
      "price" => { "territory" => "USA", "customerPrice" => "4.99" },
      "reviewNote" => "Settings > Supporter.",
      "localizations" => { "en-US" => { "name" => "Supporter", "description" => "Every color." } }
    }.merge(overrides)
  end

  def price_points
    { "data" => [
      { "id" => "pp-399", "attributes" => { "customerPrice" => "3.99" } },
      { "id" => "pp-499", "attributes" => { "customerPrice" => "4.99" } }
    ] }
  end

  # A fresh install of the purchase: nothing set yet.
  def empty_routes(found: [])
    {
      "v1/apps/app1/inAppPurchasesV2" => { "data" => found },
      "v2/inAppPurchases/iap1/versions" => { "data" => [] },
      "v1/inAppPurchaseVersions/ver-new/localizations" => { "data" => [] },
      "v2/inAppPurchases/iap1" => { "data" => { "id" => "iap1", "relationships" => {
        "iapPriceSchedule" => { "data" => nil },
        "inAppPurchaseAvailability" => { "data" => nil },
        "appStoreReviewScreenshot" => { "data" => nil }
      } } },
      "v2/inAppPurchases/iap1/pricePoints" => price_points,
      "v1/territories" => { "data" => [{ "id" => "USA" }, { "id" => "NLD" }] }
    }
  end

  def test_the_committed_file_is_valid_and_matches_the_storekit_file
    products = IAP.load(CONFIG)
    supporter = products.find { |p| p["productId"] == "io.github.yennster.fanficly.supporter" }
    refute_nil supporter
    storekit = JSON.parse(File.read(STOREKIT))
    kit = storekit["products"].find { |p| p["productID"] == supporter["productId"] && p["type"] == "NonConsumable" }
    refute_nil kit, "Supporter.storekit sells the same product"
    assert_equal "NON_CONSUMABLE", supporter["type"]
    assert_equal kit["displayPrice"], supporter["price"]["customerPrice"]
    assert_equal kit["familyShareable"], supporter["familySharable"]
    english = kit["localizations"].find { |l| l["locale"] == "en_US" }
    assert_equal english["displayName"], supporter["localizations"]["en-US"]["name"]
    assert_equal english["description"], supporter["localizations"]["en-US"]["description"]
  end

  def test_load_rejects_typos_before_anything_is_sent
    Dir.mktmpdir do |dir|
      path = File.join(dir, "p.json")
      [
        product("type" => "LIFETIME"),
        product("familySharable" => "yes"),
        product("price" => { "territory" => "US", "customerPrice" => "4.99" }),
        product("price" => { "territory" => "USA", "customerPrice" => "$4.99" }),
        product("localizations" => {}),
        product("localizations" => { "en-US" => { "name" => "x" * 31, "description" => "ok" } }),
        product("localizations" => { "en-US" => { "name" => "ok", "description" => "x" * 46 } }),
        product("productId" => "has spaces")
      ].each do |bad|
        File.write(path, JSON.generate("products" => [bad]))
        assert_raises(ArgumentError, bad.inspect) { IAP.load(path) }
      end
      File.write(path, JSON.generate("products" => []))
      assert_raises(ArgumentError) { IAP.load(path) }
    end
  end

  def test_creates_everything_for_a_new_purchase
    client = FakeClient.new(empty_routes)
    result = IAP.sync(client, "app1", [product], base_dir: __dir__)
    assert_equal "io.example.supporter", result.first.first

    create = client.write_to("v2/inAppPurchases")
    attrs = create[2][:data][:attributes]
    assert_equal "io.example.supporter", attrs[:productId]
    assert_equal "NON_CONSUMABLE", attrs[:inAppPurchaseType]
    assert_equal true, attrs[:familySharable]
    assert_equal({ data: { type: "apps", id: "app1" } }, create[2][:data][:relationships][:app])
    assert_equal 1, create[3], "a create isn't retried"

    version = client.write_to("v1/inAppPurchaseVersions")
    assert_equal "iap1", version[2][:data][:relationships][:inAppPurchase][:data][:id]
    loc = client.write_to("v2/inAppPurchaseLocalizations")
    assert_equal({ locale: "en-US", name: "Supporter", description: "Every color." }, loc[2][:data][:attributes])
    assert_equal "ver-new", loc[2][:data][:relationships][:version][:data][:id]

    price = client.write_to("v1/inAppPurchasePriceSchedules")
    assert_equal "USA", price[2][:data][:relationships][:baseTerritory][:data][:id]
    assert_equal "pp-499", price[2][:included].first[:relationships][:inAppPurchasePricePoint][:data][:id]
    assert_nil price[2][:included].first[:attributes][:startDate]

    availability = client.write_to("v1/inAppPurchaseAvailabilities")
    assert_equal true, availability[2][:data][:attributes][:availableInNewTerritories]
    assert_equal %w[USA NLD], availability[2][:data][:relationships][:availableTerritories][:data].map { |t| t[:id] }
  end

  def test_dry_run_sends_nothing
    client = FakeClient.new(empty_routes)
    result = IAP.sync(client, "app1", [product], base_dir: __dir__, dry_run: true)
    assert_empty client.writes
    assert_includes result.first.last, "create the non-consumable purchase"
    assert_includes result.first.last, "set the price to 4.99 (USA)"
  end

  def test_a_purchase_that_already_matches_changes_nothing
    existing = { "id" => "iap1", "attributes" => {
      "productId" => "io.example.supporter", "name" => "Supporter", "reviewNote" => "Settings > Supporter.", "familySharable" => true
    } }
    routes = empty_routes(found: [existing]).merge(
      "v2/inAppPurchases/iap1/versions" => { "data" => [{ "id" => "ver1", "attributes" => { "version" => 1, "state" => "APPROVED" } }] },
      "v1/inAppPurchaseVersions/ver1/localizations" => { "data" => [
        { "id" => "loc1", "attributes" => { "locale" => "en-US", "name" => "Supporter", "description" => "Every color." } }
      ] },
      "v2/inAppPurchases/iap1" => { "data" => { "id" => "iap1", "relationships" => {
        "iapPriceSchedule" => { "data" => { "id" => "iap1" } },
        "inAppPurchaseAvailability" => { "data" => { "id" => "iap1" } },
        "appStoreReviewScreenshot" => { "data" => nil }
      } } },
      "v1/inAppPurchasePriceSchedules/iap1/manualPrices" => { "data" => [
        { "id" => "p-old", "attributes" => { "startDate" => nil },
          "relationships" => { "inAppPurchasePricePoint" => { "data" => { "id" => "pp-499" } } } }
      ], "included" => [{ "id" => "pp-499", "attributes" => { "customerPrice" => "4.99" } }] },
      "v1/inAppPurchaseAvailabilities/iap1/availableTerritories" => { "data" => [{ "id" => "USA" }] }
    )
    client = FakeClient.new(routes)
    result = IAP.sync(client, "app1", [product], base_dir: __dir__)
    assert_empty client.writes
    assert_empty result.first.last
  end

  def test_changed_text_on_an_approved_purchase_starts_a_new_version
    existing = { "id" => "iap1", "attributes" => {
      "productId" => "io.example.supporter", "name" => "Old name", "reviewNote" => "Settings > Supporter.", "familySharable" => false
    } }
    routes = empty_routes(found: [existing]).merge(
      "v2/inAppPurchases/iap1/versions" => { "data" => [{ "id" => "ver1", "attributes" => { "version" => 1, "state" => "APPROVED" } }] },
      "v1/inAppPurchaseVersions/ver1/localizations" => { "data" => [
        { "id" => "loc1", "attributes" => { "locale" => "en-US", "name" => "Supporter", "description" => "Old." } }
      ] },
      "v1/inAppPurchaseVersions/ver-new/localizations" => { "data" => [
        { "id" => "loc2", "attributes" => { "locale" => "en-US", "name" => "Supporter", "description" => "Old." } }
      ] }
    )
    client = FakeClient.new(routes)
    IAP.sync(client, "app1", [product], base_dir: __dir__)
    patch = client.write_to("v2/inAppPurchases/iap1")
    assert_equal({ "name" => "Supporter", "familySharable" => true }, patch[2][:data][:attributes])
    refute_nil client.write_to("v1/inAppPurchaseVersions")
    loc = client.write_to("v2/inAppPurchaseLocalizations/loc2")
    assert_equal({ name: "Supporter", description: "Every color." }, loc[2][:data][:attributes])
    assert_nil client.write_to("v2/inAppPurchaseLocalizations"), "the copied locale is edited, not added again"
  end

  def test_a_rejected_version_isnt_edited_the_fix_goes_in_a_new_one
    existing = { "id" => "iap1", "attributes" => {
      "productId" => "io.example.supporter", "name" => "Supporter", "reviewNote" => "Settings > Supporter.", "familySharable" => true
    } }
    routes = empty_routes(found: [existing]).merge(
      "v2/inAppPurchases/iap1/versions" => { "data" => [{ "id" => "ver1", "attributes" => { "version" => 1, "state" => "REJECTED" } }] },
      "v1/inAppPurchaseVersions/ver1/localizations" => { "data" => [
        { "id" => "loc1", "attributes" => { "locale" => "en-US", "name" => "Supporter", "description" => "Old." } }
      ] },
      "v1/inAppPurchaseVersions/ver-new/localizations" => { "data" => [
        { "id" => "loc2", "attributes" => { "locale" => "en-US", "name" => "Supporter", "description" => "Old." } }
      ] }
    )
    client = FakeClient.new(routes)
    IAP.sync(client, "app1", [product], base_dir: __dir__)
    refute_nil client.write_to("v1/inAppPurchaseVersions")
    assert_nil client.write_to("v2/inAppPurchaseLocalizations/loc1"), "the rejected version stays as it was"
    refute_nil client.write_to("v2/inAppPurchaseLocalizations/loc2")
  end

  def test_changed_text_waits_while_a_version_is_with_app_review
    existing = { "id" => "iap1", "attributes" => {
      "productId" => "io.example.supporter", "name" => "Supporter", "reviewNote" => "Settings > Supporter.", "familySharable" => true
    } }
    routes = empty_routes(found: [existing]).merge(
      "v2/inAppPurchases/iap1/versions" => { "data" => [{ "id" => "ver1", "attributes" => { "version" => 1, "state" => "WAITING_FOR_REVIEW" } }] },
      "v1/inAppPurchaseVersions/ver1/localizations" => { "data" => [
        { "id" => "loc1", "attributes" => { "locale" => "en-US", "name" => "Supporter", "description" => "Old." } }
      ] }
    )
    client = FakeClient.new(routes)
    result = IAP.sync(client, "app1", [product], base_dir: __dir__)
    assert_nil client.write_to("v1/inAppPurchaseVersions")
    assert(result.first.last.any? { |c| c.include?("with App Review") })
    refute_nil client.write_to("v1/inAppPurchasePriceSchedules"), "the other steps still run"
  end

  def test_an_availability_with_no_territories_counts_as_unset
    routes = empty_routes.merge(
      "v2/inAppPurchases/iap1" => { "data" => { "id" => "iap1", "relationships" => {
        "iapPriceSchedule" => { "data" => nil },
        "inAppPurchaseAvailability" => { "data" => { "id" => "iap1" } },
        "appStoreReviewScreenshot" => { "data" => nil }
      } } },
      "v1/inAppPurchaseAvailabilities/iap1/availableTerritories" => { "data" => [] }
    )
    client = FakeClient.new(routes)
    IAP.sync(client, "app1", [product], base_dir: __dir__)
    refute_nil client.write_to("v1/inAppPurchaseAvailabilities")
  end

  def test_asks_for_the_right_product_and_territory_and_follows_pages
    pages = [
      { "data" => [{ "id" => "pp-399", "attributes" => { "customerPrice" => "3.99" } }],
        "links" => { "next" => "https://api.appstoreconnect.apple.com/v2/inAppPurchases/iap1/pricePoints?cursor=2" } },
      { "data" => [{ "id" => "pp-499", "attributes" => { "customerPrice" => "4.99" } }] }
    ]
    routes = empty_routes.merge(
      "v2/inAppPurchases/iap1/pricePoints" => ->(_) { pages[0] },
      "https://api.appstoreconnect.apple.com/v2/inAppPurchases/iap1/pricePoints?cursor=2" => ->(_) { pages[1] }
    )
    client = FakeClient.new(routes)
    IAP.sync(client, "app1", [product], base_dir: __dir__)
    find = client.calls.find { |c| c[1] == "v1/apps/app1/inAppPurchasesV2" }
    assert_equal "io.example.supporter", find[2]["filter[productId]"]
    points = client.calls.find { |c| c[1] == "v2/inAppPurchases/iap1/pricePoints" }
    assert_equal "USA", points[2]["filter[territory]"]
    price = client.write_to("v1/inAppPurchasePriceSchedules")
    assert_equal "pp-499", price[2][:included].first[:relationships][:inAppPurchasePricePoint][:data][:id], "found on the second page"
  end

  def test_family_sharing_is_never_turned_off
    existing = { "id" => "iap1", "attributes" => {
      "productId" => "io.example.supporter", "name" => "Supporter", "reviewNote" => "Settings > Supporter.", "familySharable" => true
    } }
    client = FakeClient.new(empty_routes(found: [existing]))
    result = IAP.sync(client, "app1", [product("familySharable" => false)], base_dir: __dir__)
    assert_nil client.write_to("v2/inAppPurchases/iap1")
    assert(result.first.last.any? { |c| c.include?("Family Sharing") })
  end

  def test_a_price_point_that_doesnt_exist_fails_without_posting
    client = FakeClient.new(empty_routes.merge("v2/inAppPurchases/iap1/pricePoints" => price_points))
    assert_raises(ArgumentError) do
      IAP.sync(client, "app1", [product("price" => { "territory" => "USA", "customerPrice" => "4.95" })], base_dir: __dir__)
    end
    assert_nil client.write_to("v1/inAppPurchasePriceSchedules")
  end

  def test_uploads_the_review_screenshot_in_parts_and_commits_its_checksum
    Dir.mktmpdir do |dir|
      bytes = "PNGDATA".b
      File.binwrite(File.join(dir, "shot.png"), bytes)
      sent = []
      upload = ->(method, url, headers, part) { sent << [method, url, headers, part] }
      client = FakeClient.new(empty_routes)
      IAP.sync(client, "app1", [product("reviewScreenshot" => "shot.png")], base_dir: dir, upload: upload)
      reserve = client.write_to("v1/inAppPurchaseAppStoreReviewScreenshots")
      assert_equal({ fileName: "shot.png", fileSize: 7 }, reserve[2][:data][:attributes])
      assert_equal [["PUT", "https://upload.example/1", { "Content-Type" => "image/png" }, "PNG"],
                    ["PUT", "https://upload.example/2", {}, "DATA"]], sent
      commit = client.write_to("v1/inAppPurchaseAppStoreReviewScreenshots/shot1")
      assert_equal({ uploaded: true, sourceFileChecksum: Digest::MD5.hexdigest(bytes) }, commit[2][:data][:attributes])
    end
  end

  def test_the_same_screenshot_isnt_uploaded_again
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "shot.png"), "PNGDATA")
      routes = empty_routes.merge(
        "v2/inAppPurchases/iap1" => { "data" => { "id" => "iap1", "relationships" => {
          "iapPriceSchedule" => { "data" => nil }, "inAppPurchaseAvailability" => { "data" => nil },
          "appStoreReviewScreenshot" => { "data" => { "id" => "shot0" } }
        } } },
        "v1/inAppPurchaseAppStoreReviewScreenshots/shot0" => { "data" => { "id" => "shot0",
          "attributes" => { "sourceFileChecksum" => Digest::MD5.hexdigest("PNGDATA") } } }
      )
      client = FakeClient.new(routes)
      IAP.sync(client, "app1", [product("reviewScreenshot" => "shot.png")], base_dir: dir, upload: ->(*) { flunk })
      assert_nil client.write_to("v1/inAppPurchaseAppStoreReviewScreenshots")
      refute(client.writes.any? { |c| c.first == :delete })
    end
  end

  def test_a_missing_screenshot_file_is_reported_not_fatal
    lines = []
    client = FakeClient.new(empty_routes)
    IAP.sync(client, "app1", [product("reviewScreenshot" => "nope.png")], base_dir: __dir__, log: ->(l) { lines << l })
    assert(lines.any? { |l| l.include?("Missing Metadata") })
    assert_nil client.write_to("v1/inAppPurchaseAppStoreReviewScreenshots")
  end
end
