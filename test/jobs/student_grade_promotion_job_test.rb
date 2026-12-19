require "test_helper"

# 阶段 5：7/1 自动升年级已停用，Job 仅作兼容保留，不再改动数据（批次逻辑见 GradePromotion）。
class StudentGradePromotionJobTest < ActiveJob::TestCase
  test "job is a no-op compatibility shim after phase 5" do
    seventh = students(:student_7_1)
    eighth = students(:student_8_1)

    assert_no_changes -> { [ seventh.reload.grade_id, eighth.reload.grade_id ] } do
      StudentGradePromotionJob.perform_now
    end
    assert_equal 0, GradePromotion.count
    assert_equal 0, SemesterAuditLog.where(event: "grade_promotion").count
  end

  test "recurring schedule no longer enrolls the promotion job" do
    config = YAML.load_file(Rails.root.join("config/recurring.yml"))
    production = config["production"] || {}

    assert_nil production["student_grade_promotion"]
  end
end
