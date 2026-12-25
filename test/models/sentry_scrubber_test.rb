require "test_helper"

class SentryScrubberTest < ActiveSupport::TestCase
  FakeRequest = Struct.new(:data, :query_string)
  FakeEvent = Struct.new(:request, :breadcrumbs, :user)

  test "filters personal fields from request params" do
    event = FakeEvent.new(FakeRequest.new({
      "captcha" => "AB3D",
      "student" => {
        "name" => "张三",
        "phone" => "13800000000",
        "address" => "某路 1 号",
        "remark" => "备注明细",
        "birthday" => "2000-01-01",
        "grade_id" => "7",
        "guardians_attributes" => { "0" => { "name" => "李四", "phone" => "13900000000" } }
      }
    }, nil), [], {})

    SentryScrubber.call(event)

    student = event.request.data["student"]
    assert_equal "[Filtered]", student["name"]
    assert_equal "[Filtered]", student["phone"]
    assert_equal "[Filtered]", student["address"]
    assert_equal "[Filtered]", student["remark"]
    assert_equal "[Filtered]", student["birthday"]
    assert_equal "7", student["grade_id"]
    # guardians_attributes 整个哈希按 guardian 键过滤
    assert_equal "[Filtered]", student["guardians_attributes"]
    assert_equal "[Filtered]", event.request.data["captcha"]
  end

  test "filters the query string and breadcrumb data" do
    breadcrumb = Sentry::Breadcrumb.new(
      category: "http", data: { "q[name_cont]" => "张", "controller" => "mobile/students" }
    )
    event = FakeEvent.new(FakeRequest.new({}, "q[name_cont]=张&page=2"), [ breadcrumb ], {})

    SentryScrubber.call(event)

    assert_equal "[Filtered]", event.request.query_string
    assert_equal "[Filtered]", breadcrumb.data["q[name_cont]"]
    assert_equal "mobile/students", breadcrumb.data["controller"]
  end

  test "keeps only the account id in user context" do
    event = FakeEvent.new(nil, [], { id: 7, ip_address: "1.2.3.4", username: "user1", email: "a@b.c" })

    SentryScrubber.call(event)

    assert_equal({ id: 7 }, event.user)
  end

  test "serializes non primitive values instead of failing" do
    upload = Object.new
    def upload.to_s = "#<UploadedFile>"
    event = FakeEvent.new(FakeRequest.new({ "file" => upload }, nil), [], {})

    SentryScrubber.call(event)

    assert_equal "#<UploadedFile>", event.request.data["file"]
  end
end

class SentryConfigurationTest < ActiveSupport::TestCase
  test "collects request bodies but no cookies, query strings or user info" do
    config = Sentry.configuration

    assert_includes config.data_collection.http_bodies, :incoming_request
    assert_equal :off, config.data_collection.url_query_params.mode
    assert_equal :off, config.data_collection.cookies.mode
    refute config.data_collection.user_info
    assert_equal 0.1, config.traces_sample_rate
    assert_nil config.profiles_sample_rate
    assert_equal %w[production], config.enabled_environments

    event = SentryScrubberTest::FakeEvent.new(
      SentryScrubberTest::FakeRequest.new({ "student" => { "name" => "张三" } }, nil), [], {}
    )
    config.before_send.call(event, nil)
    assert_equal "[Filtered]", event.request.data["student"]["name"]

    transaction = SentryScrubberTest::FakeEvent.new(
      SentryScrubberTest::FakeRequest.new({ "student" => { "phone" => "138" } }, nil), [], { id: 1, ip_address: "1.2.3.4" }
    )
    config.before_send_transaction.call(transaction, nil)
    assert_equal "[Filtered]", transaction.request.data["student"]["phone"]
    assert_equal({ id: 1 }, transaction.user)
  end
end
