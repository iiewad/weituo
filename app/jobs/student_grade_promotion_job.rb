# 每年 7 月 1 日 00:00（北京时间，见 config/recurring.yml）自动把所有校区学员升入下一年级。
# 只更新学员年级，不动班级报名与考勤；已删除学员、字典里没有下一年级、已在最高年级的学员保持不变。
class StudentGradePromotionJob < ApplicationJob
  queue_as :default

  def perform
    Campuse.find_each { |campuse| promote_campuse(campuse) }
  end

  private
    # 按年级从高到低逐级更新：升到高年级的学员不会再被同一轮升级重复升一级。
    def promote_campuse(campuse)
      grades_by_level = campuse.grades.index_by(&:level)

      Student.transaction do
        grades_by_level.keys.sort.reverse_each do |level|
          next_grade = grades_by_level[level + 1]
          next if next_grade.nil?

          campuse.students.active
            .where(grade_id: grades_by_level[level].id)
            .update_all(grade_id: next_grade.id, updated_at: Time.current)
        end
      end
    end
end
