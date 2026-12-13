require "test_helper"

class Admin::TimeSlotsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists time slots of the current campus" do
    get admin_time_slots_path

    assert_response :success
    assert_select "h1", text: "时段管理"
    assert_select "td", text: "08:00"
    assert_select "td", text: "09:30"
  end

  test "create adds a time slot to the current campus" do
    assert_difference -> { TimeSlot.count }, 1 do
      post admin_time_slots_path, params: { time_slot: { start_time: "14:00", end_time: "15:30" } }
    end

    assert_redirected_to admin_time_slots_path
    time_slot = TimeSlot.find_by!(campuse: campuses(:campuse_1), start_time: "14:00", end_time: "15:30")
    assert_equal "14:00", time_slot.start_time.strftime("%H:%M")
    assert_match "时段已添加", flash[:notice]
  end

  test "create rejects a duplicate range in the same campus" do
    assert_no_difference -> { TimeSlot.count } do
      post admin_time_slots_path, params: { time_slot: { start_time: "08:00", end_time: "09:30" } }
    end

    assert_redirected_to admin_time_slots_path
    assert_match "在当前校区已存在", flash[:alert]
  end

  test "create rejects an end time not after the start time" do
    assert_no_difference -> { TimeSlot.count } do
      post admin_time_slots_path, params: { time_slot: { start_time: "14:00", end_time: "13:00" } }
    end

    assert_redirected_to admin_time_slots_path
    assert_match "必须晚于开始时间", flash[:alert]
  end

  test "import creates time slots from pasted text" do
    assert_difference -> { TimeSlot.count }, 2 do
      post import_admin_time_slots_path, params: { time_slots_text: "7:30-10:00\n 10:00-12:30 " }
    end

    assert_redirected_to admin_time_slots_path
    assert_match "新增 2 个时段", flash[:notice]
    assert TimeSlot.exists?(campuse: campuses(:campuse_1), start_time: "07:30", end_time: "10:00")
  end

  test "import skips invalid or existing lines" do
    post import_admin_time_slots_path, params: { time_slots_text: "8:00-9:30\nbad" }

    assert_redirected_to admin_time_slots_path
    assert_match "没有新增时段", flash[:alert]
  end

  test "import requires pasted text" do
    post import_admin_time_slots_path, params: { time_slots_text: "  " }

    assert_redirected_to admin_time_slots_path
    assert_match "请粘贴", flash[:alert]
  end

  test "update changes the time slot" do
    time_slot = time_slots(:one)

    put admin_time_slot_path(time_slot), params: { time_slot: { start_time: "07:30", end_time: "09:00" } }

    assert_redirected_to admin_time_slots_path
    assert_equal "07:30", time_slot.reload.start_time.strftime("%H:%M")
    assert_equal "09:00", time_slot.end_time.strftime("%H:%M")
    assert_match "时段已更新", flash[:notice]
  end

  test "destroy removes the time slot" do
    time_slot = time_slots(:two)

    assert_difference -> { TimeSlot.count }, -1 do
      delete admin_time_slot_path(time_slot)
    end

    assert_redirected_to admin_time_slots_path
    assert_match "时段已删除", flash[:notice]
  end

  test "destroy is blocked while the time slot is used" do
    time_slot = time_slots(:one)
    semester_klasses(:sk_math_3).update!(time_slot: time_slot)

    assert_no_difference -> { TimeSlot.count } do
      delete admin_time_slot_path(time_slot)
    end

    assert_redirected_to admin_time_slots_path
    assert_match "该时段已被班级或课次使用", flash[:alert]
    assert TimeSlot.exists?(time_slot.id)
  end

  test "time slots of another campus are not reachable" do
    other_campuse = Campuse.create!(school: schools(:school_1), name: "区2")
    foreign = TimeSlot.create!(campuse: other_campuse, start_time: "08:00", end_time: "09:30")

    put admin_time_slot_path(foreign), params: { time_slot: { start_time: "06:00", end_time: "07:00" } }
    assert_response :not_found

    delete admin_time_slot_path(foreign)
    assert_response :not_found
  end

  test "managers can manage time slots" do
    sign_in_as users(:two)

    get admin_time_slots_path

    assert_response :success
  end

  test "grade directors cannot manage time slots" do
    sign_in_as create_grade_director

    get admin_time_slots_path

    assert_redirected_to root_path
    assert_match "无权限执行此操作", flash[:alert]
  end

  private
    def create_grade_director
      user = User.create!(name: "时段主任#{User.count}", password: "password")
      UserCampuse.create!(
        user:, campuse: campuses(:campuse_1), role: "grade_director",
        grade_ids: [ grades(:grade_7).id ], genre_ids: [ "TG" ]
      )
      user
    end
end
