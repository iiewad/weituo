require "test_helper"

class CampuseReserveRateThresholdTest < ActiveSupport::TestCase
  test "defaults to 50 percent for new campuses" do
    campuse = Campuse.new(name: "合成校区", school: schools(:school_1))

    assert_equal 50, campuse.reserve_rate_threshold
  end

  test "accepts boundary values 0 and 100" do
    campuse = campuses(:campuse_1)

    assert campuse.update(reserve_rate_threshold: 0)
    assert campuse.update(reserve_rate_threshold: 100)
  end

  test "rejects values outside 0..100" do
    campuse = campuses(:campuse_1)

    refute campuse.update(reserve_rate_threshold: -1)
    assert_includes campuse.errors[:reserve_rate_threshold].join, "greater than or equal to 0"

    refute campuse.update(reserve_rate_threshold: 101)
    assert_includes campuse.errors[:reserve_rate_threshold].join, "less than or equal to 100"
  end

  test "does not rename or reuse reserve_min_attendances" do
    campuse = campuses(:campuse_1)

    assert campuse.respond_to?(:reserve_rate_threshold)
    assert campuse.respond_to?(:reserve_min_attendances)
    assert_not_equal campuse.reserve_rate_threshold, campuse.reserve_min_attendances
  end
end
