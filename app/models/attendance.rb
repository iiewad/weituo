class Attendance < ApplicationRecord
  include AASM
  belongs_to :course
  belongs_to :klass_student
  belongs_to :marked_by, class_name: "User", optional: true
  # 转出目标班；用于在原班提示学员去哪个班反向转出回来
  belongs_to :transfer_target_klass, class_name: "SemesterKlass", optional: true
  enum :status, [ :absent, :normal, :filled, :personal_leave, :sick_leave, :quit, :transfer, :transfer_in ]
  # 转出前的真实考勤：反向转回原班时恢复这些状态，而不是一律改成「转入」。
  RESTORABLE_BEFORE_TRANSFER = %w[normal absent personal_leave sick_leave filled quit].freeze
  # 校验一个学员一个课程只能有一个考勤记录
  validates :klass_student_id, uniqueness: { scope: :course_id }
  validates :remark, length: { maximum: 500 }
  # 只有已开课课次才有考勤；所有事件统一加守卫，防止异常数据绕过界面直接改写
  STARTED_GUARD = -> { course.started? }
  aasm column: :status, enum: true do
    state :absent
    state :normal, initial: true
    state :filled
    state :personal_leave
    state :sick_leave
    state :quit
    state :transfer
    # 转入：目标班入班课次之前的课次标记，表示该课次学员尚未转入本班、未在本班就读。
    # 除真实反向转班外只读：缺课 / 请假 / 补课 / 退课等 mark_* 的 from 都不含它，
    # 唯一允许的出口是 mark_transfer（从转入班转入前的课次反向转出回原班）。
    state :transfer_in

    # 恢复正常：纠正误点的缺课 / 请假 / 补课；退课须走班级底部「撤销」，转入 / 转出不可撤销
    event :mark_normal do
      transitions from: [ :absent, :personal_leave, :sick_leave, :filled ], to: :normal, guard: STARTED_GUARD
    end

    event :mark_personal_leave do
      transitions from: [ :absent, :normal, :filled ], to: :personal_leave, guard: STARTED_GUARD
    end

    event :mark_absent do
      transitions from: [ :normal, :filled ], to: :absent, guard: STARTED_GUARD
    end

    event :mark_sick_leave do
      transitions from: [ :absent, :normal, :filled ], to: :sick_leave, guard: STARTED_GUARD
    end

    # 补课销假：只针对缺课/请假后补课。退课学员回班应走班级底部「撤销」，转出需到转入班反向转出，
    # 否则考勤记为补课但报名仍是 out/transfer，后续课次继续生成退/转状态。
    event :mark_filled do
      transitions from: [ :absent, :personal_leave, :sick_leave ], to: :filled, guard: STARTED_GUARD
    end

    event :mark_quit do
      after do
        # 报名可能已归档（历史数据 / 并发移出），取不到时不阻塞考勤级联
        ks = KlassStudent.active.find_by(
          semester_klass_id: course.semester_klass_id,
          student_id: klass_student.student_id
        )
        ks.mark_out! if ks&.in?
        # 只同步已开课课次；未开课课次等开课时再按报名状态生成
        course.semester_klass.courses.where("seq > ? AND start_date IS NOT NULL", course.seq).each do |c|
          attendance = c.attendances.find_or_create_by!(klass_student: klass_student)
          attendance.update!(status: "quit")
        end
      end
      transitions from: [ :absent, :normal, :personal_leave, :sick_leave, :filled ], to: :quit, guard: STARTED_GUARD
    end

    event :mark_transfer do
      after do
        # 记录被转出覆盖前的真实考勤，反向转回原班时用来恢复
        previous = status_before_last_save
        update_column(:status_before_transfer, previous) if Attendance::RESTORABLE_BEFORE_TRANSFER.include?(previous)

        # 报名可能已归档（历史数据 / 并发移出），取不到时不阻塞考勤级联
        ks = KlassStudent.active.find_by(
          semester_klass_id: course.semester_klass_id,
          student_id: klass_student.student_id
        )
        ks.mark_transfer! if ks && ks.status.in?([ "in", "out" ])
        # 后续已开课的课次补「转出」标记：没有考勤记录的行，以及开课时自动生成、
        # 从未人工录入的空行（默认「正常」且无操作人）都按缺口处理；
        # 已有真实考勤（人工录入过 / 缺课 / 请假 / 补课 / 退课）的行保留原记录，不覆盖。
        course.semester_klass.courses.where("seq > ? AND start_date IS NOT NULL", course.seq).each do |c|
          attendance = c.attendances.find_or_create_by!(klass_student: klass_student)
          next unless attendance.previously_new_record? || attendance.unmarked_default?

          attendance.update!(status: "transfer")
        end
      end
      # transfer_in 也允许转出：学员在转入班入班课次之前反向转回原班时，
      # 所选课次本来就是转入前的「未在本班就读」行。
      transitions from: [ :absent, :normal, :personal_leave, :sick_leave, :quit, :filled, :transfer_in ], to: :transfer, guard: STARTED_GUARD
    end
  end

  # 考勤状态展示：单字用于密集矩阵、全称用于悬停与图例、color 配合 badge-soft 柔和底。
  # 按语义分组：到课(success) / 请假(warning) / 缺课(error) / 退转(neutral)。
  STATUS_META = {
    "normal"         => { label: "√", name: "正常", color: "success" },
    "filled"         => { label: "补", name: "补课", color: "success" },
    "absent"         => { label: "缺", name: "缺课", color: "error" },
    "personal_leave" => { label: "事", name: "事假", color: "warning" },
    "sick_leave"     => { label: "病", name: "病假", color: "warning" },
    "quit"           => { label: "退", name: "退课", color: "neutral" },
    "transfer"       => { label: "转", name: "转出", color: "neutral" },
    "transfer_in"    => { label: "入", name: "转入", color: "neutral" }
  }.freeze

  # 展示用补课时间：优先取登记的补课日期时间，未填写时退回到课次日期与时段
  def makeup_time_label(short: false)
    return makeup_at.strftime(short ? "%m-%d %H:%M" : "%Y-%m-%d %H:%M") if makeup_at.present?
    return nil unless course&.start_date

    date = course.start_date.strftime(short ? "%m-%d" : "%Y-%m-%d")
    slot = course.effective_time_slot
    return date if slot.blank?

    time = short ? slot.start_time.strftime("%H:%M") : slot.label
    "#{date} #{time}"
  end

  # 开课时自动生成、从未人工录入的空行：默认「正常」且没有操作人。
  # 这类行不代表真实出勤，转出 / 转入级联时按缺口处理。
  def unmarked_default?
    normal? && marked_by_id.nil?
  end

  def status_meta
    STATUS_META[status] || {}
  end

  def badge_class
    status_meta[:color] || "ghost"
  end

  def status_label
    status_meta[:label] || "—"
  end

  def status_name
    status_meta[:name] || "未录入"
  end
end
