require "test_helper"

class SeedImporter::StudentFillerTest < ActiveSupport::TestCase
  Filler = SeedImporter::StudentFiller

  test "target_size 稳定在 10..20 且按稳定键确定" do
    key = "城东校区|2026 秋季学期|7|数学|TG|1|1"
    assert_equal Filler.target_size(key), Filler.target_size(key)
    assert Filler.target_size(key).between?(Filler::MIN_SIZE, Filler::MAX_SIZE)

    values = 200.times.map { |index| Filler.target_size("合成班-#{index}") }
    assert(values.all? { |size| size.between?(Filler::MIN_SIZE, Filler::MAX_SIZE) }, "人数越界：#{values.minmax}")
    assert values.uniq.size > 1, "不同班级应有人数差异"
  end

  test "fill! 补足 10-20 名学员：性别混合、姓名唯一、重复调用不再新增" do
    klass = build_klass

    created = Filler.fill!(klass)
    size = klass.klass_students.active.count

    assert_equal created, size
    assert(size.between?(10, 20), "班级人数应为 10-20，实际 #{size}")

    students = klass.klass_students.active.includes(:student).map(&:student)
    assert_equal %w[female male], students.map(&:gender).uniq.sort
    assert_equal students.size, students.map(&:name).uniq.size, "班内姓名不应重复"
    assert(students.all? { |student| student.grade_id == klass.grade_id && student.campuse_id == klass.campuse_id })

    assert_equal 0, Filler.fill!(klass)
    assert_equal size, klass.klass_students.active.count
  end

  test "同一业务班级重建后人数与姓名一致" do
    first = build_klass(seq: 9)
    Filler.fill!(first)
    first_students = first.klass_students.active.includes(:student).map { |row| row.student.name }.sort

    first.klass_students.destroy_all
    first.destroy!
    second = build_klass(seq: 9)
    Filler.fill!(second)
    second_students = second.klass_students.active.includes(:student).map { |row| row.student.name }.sort

    assert_equal first_students, second_students
  end

  test "purge_imported! 清理无在班记录的导入学员并保留其余学员" do
    klass = build_klass
    Filler.fill!(klass, remark: Filler::IMPORT_REMARK)
    kept_ids = klass.klass_students.active.pluck(:student_id)
    orphan = campuses(:campuse_1).students.create!(name: "孤立的导入学员", remark: Filler::IMPORT_REMARK)
    plain = campuses(:campuse_1).students.create!(name: "普通学员")

    Filler.purge_imported!(campuses(:campuse_1))

    refute Student.exists?(orphan.id), "无在班记录的导入学员应被清理"
    assert Student.exists?(plain.id), "无导入标记的学员不应被清理"
    kept_ids.each { |id| assert Student.exists?(id), "在班学员不应被清理" }
  end

  private
    def build_klass(overrides = {})
      SemesterKlass.create!({
        campuse: campuses(:campuse_1), semester: semesters(:semester_current),
        grade: grades(:grade_7), subject: subjects(:math), teacher: teachers(:math_teacher_1),
        genre: "TG", seq: 9, times: 16
      }.merge(overrides))
    end
end
