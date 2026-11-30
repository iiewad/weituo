# 学员「管理人」归属：只看当前学期在班（status=in、未归档）的报名，
# 取班型等级最高的一条，归属到该班年级 + 班型对应的管理人（管理员或年级主任）。
# 动态计算，不落库；退课 / 转出 / 移出后重新读取即为新的归属。
class GradeDirectorAssignment
  # 返回 { student_id => User }，没有对应管理人的学员不出现在结果里
  def self.for_students(student_ids, campuse:, semester:)
    ids = Array(student_ids).compact.uniq
    return {} if ids.empty? || campuse.blank? || semester.blank?

    # 同一最高班型可能在多个年级的班级出现（例如升级后旧班仍在读）：
    # 先按班型等级、再按「班级年级 = 学生当前年级」、最后按班级 id 稳定排序，
    # 保证归属确定，并优先当前年级的管理人。
    rows = KlassStudent.active
      .joins(:semester_klass, :student)
      .where(student_id: ids, status: "in")
      .where(semester_klasses: { campuse_id: campuse.id, semester_id: semester.id })
      .pluck(
        "klass_students.student_id",
        "students.grade_id",
        "semester_klasses.grade_id",
        "semester_klasses.genre",
        "semester_klasses.id"
      )
      .sort_by do |student_id, student_grade_id, grade_id, genre, semester_klass_id|
        [
          student_id,
          -(SemesterKlass::GENRE_RANK[genre] || -1),
          grade_id == student_grade_id ? 0 : 1,
          semester_klass_id
        ]
      end

    top = {}
    rows.each do |student_id, _student_grade_id, grade_id, genre, _semester_klass_id|
      top[student_id] ||= [ grade_id, genre ]
    end
    return {} if top.empty?

    lookup = {}
    UserCampuse.student_managers.where(campuse_id: campuse.id)
      .joins(:user).where(users: { archived_at: nil })
      .includes(:user).each do |user_campuse|
        Array(user_campuse.grade_ids).map(&:to_i).each do |grade_id|
          Array(user_campuse.genre_ids).each do |genre|
            lookup[[ grade_id, genre ]] ||= user_campuse.user
          end
        end
      end

    top.to_h do |student_id, (grade_id, genre)|
      [ student_id, lookup[[ grade_id.to_i, genre ]] ]
    end.compact
  end
end
