require "test_helper"

class StudentMergeTest < ActiveSupport::TestCase
  setup do
    @campuse = campuses(:campuse_1)
    @grade = grades(:grade_7)
    @actor = users(:one)
  end

  test "validates source uniqueness and source differs from target" do
    source = Student.create!(name: "合并记录测试", campuse: @campuse, grade: @grade)
    target = Student.create!(name: "合并记录测试", campuse: @campuse, grade: @grade)

    same = StudentMerge.new(campuse: @campuse, source_student: source, target_student: source, actor: @actor)
    assert_not same.valid?
    assert_includes same.errors[:target_student_id], "不能与被合并学员相同"

    StudentMerge.create!(campuse: @campuse, source_student: source, target_student: target, actor: @actor)
    duplicate = StudentMerge.new(campuse: @campuse, source_student: source, target_student: target, actor: @actor)
    assert_not duplicate.valid?
    assert duplicate.errors[:source_student_id].any?
  end

  test "final target follows chained merges" do
    first = Student.create!(name: "链式记录测试", campuse: @campuse, grade: @grade)
    middle = Student.create!(name: "链式记录测试", campuse: @campuse, grade: @grade)
    last = Student.create!(name: "链式记录测试", campuse: @campuse, grade: @grade)
    first_merge = StudentMerge.create!(
      campuse: @campuse, source_student: first, target_student: middle, actor: @actor
    )
    second_merge = StudentMerge.create!(
      campuse: @campuse, source_student: middle, target_student: last, actor: @actor
    )

    assert_equal last, StudentMerge.final_target_for(first.id)
    assert_equal middle, first_merge.reload.target_student
    assert_equal last, StudentMerge.final_target_for(middle)
    assert_nil StudentMerge.final_target_for(last)
    destinations = StudentMerge.destinations_for([ first.id, middle.id, last.id ])
    assert_equal last.id, destinations[first.id].id
    assert_equal last.id, destinations[middle.id].id
    assert_not destinations.key?(last.id)
    assert_equal second_merge, StudentMerge.recent.first
  end

  test "merged source cannot be restored" do
    source = Student.create!(name: "恢复限制测试", campuse: @campuse, grade: @grade)
    target = Student.create!(name: "恢复限制测试", campuse: @campuse, grade: @grade)
    StudentMerge.create!(campuse: @campuse, source_student: source, target_student: target, actor: @actor)
    source.update!(deleted_at: Time.current)

    assert_not source.update(deleted_at: nil)
    assert_includes source.errors[:base], "该学员已合并至其他学员，不能恢复"
    assert_raises(ActiveRecord::RecordInvalid) { source.restore! }
    assert source.reload.deleted?
  end
end
