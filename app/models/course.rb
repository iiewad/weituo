class Course < ApplicationRecord
  belongs_to :semester_klass, inverse_of: :courses
  belongs_to :classroom, optional: true
  belongs_to :time_slot, optional: true
  has_many :attendances, dependent: :destroy

  validate :classroom_matches_campuse
  validate :time_slot_matches_campuse

  # 未单独指定教室时跟随班级默认教室；班级换教室后自动生效
  def effective_classroom
    classroom || semester_klass.classroom
  end

  # 未单独指定时段时跟随班级默认时段；班级换时段后自动生效
  def effective_time_slot
    time_slot || semester_klass.time_slot
  end

  def start!(date = Date.today)
    transaction do
      # 锁定课次行：并发开同一课次时串行化，避免重复插入考勤撞唯一索引
      lock!
      return false if started? || !previous_courses_started?

      update!(start_date: date)
      semester_klass.klass_students.find_each do |ks|
        attendance = attendances.find_or_create_by!(klass_student_id: ks.id)
        # 退课 / 转出学员继续留在班级，后续开课沿用其报名状态生成对应考勤
        if ks.status == "out"
          attendance.update!(status: "quit")
        elsif ks.status == "transfer"
          attendance.update!(status: "transfer")
        elsif ks.status == "in" && ks.transfer_in_seq && seq < ks.transfer_in_seq
          # 转入学员入班课次之前的课次后补开课时标记「转入」；已有真实考勤保留，只改缺口默认行
          attendance.update!(status: "transfer_in") if attendance.previously_new_record?
        end
      end
    end

    true
  end

  def started?
    start_date.present?
  end

  # 修改已开课课次的开课日期：cascade 时把后面已开课的课次按「新日期 + 间隔 × 次序」顺延，
  # 未开课课次不受影响；考勤不按日期取数，改日期不影响任何考勤记录。
  def reschedule!(date, cascade: false, interval_days: 7)
    transaction do
      update!(start_date: date)
      next unless cascade

      later_started_courses.each_with_index do |course, index|
        course.update!(start_date: date + (index + 1) * interval_days)
      end
    end
  end

  def later_started_courses
    semester_klass.courses.where("seq > ?", seq).where.not(start_date: nil).order(:seq).to_a
  end

  # 开课必须按课次顺序：前面仍有未开课课次时不能跳着开
  def previous_courses_started?
    semester_klass.courses.where("seq < ?", seq).where(start_date: nil).none?
  end

  private
    def classroom_matches_campuse
      return if classroom_id.blank? || semester_klass.blank?
      return errors.add(:classroom_id, "教室不存在") if classroom.blank?

      errors.add(:classroom_id, "与班级不属于同一校区") if classroom.campuse_id != semester_klass.campuse_id
    end

    def time_slot_matches_campuse
      return if time_slot_id.blank? || semester_klass.blank?
      return errors.add(:time_slot_id, "时段不存在") if time_slot.blank?

      errors.add(:time_slot_id, "与班级不属于同一校区") if time_slot.campuse_id != semester_klass.campuse_id
    end
end
