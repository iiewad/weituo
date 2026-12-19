# 班级考勤矩阵的行渲染上下文：show 与考勤行流式替换共用，调用前需先设置 @sk。
module KlassDetailContext
  extend ActiveSupport::Concern

  private
    def set_klass_row_context
      @klass_students = @sk.klass_students
        .includes(student: [ :grade, :day_school ], transfer_source_klass: [ :grade, :subject ])
        .to_a
      @student_tags_by_student_id = student_category_tags_by_student_id
      # 在班学员中与同学期同阶段其它在班班级时段冲突的明细：考勤行标「冲突」并悬停看冲突班级
      @conflicting_klass_names_by_student_id = ScheduleConflict.conflicting_klass_names_by_student(
        @sk,
        student_ids: @klass_students.select { |klass_student| klass_student.status == "in" }.map(&:student_id)
      )
      # 本学期已排除 / 审批中的学员，考勤页行内标记并跳过重复发起
      @exclusion_by_student_id = if Current.semester && @sk.semester_id == Current.semester.id
        StudentExclusion.active
          .where(semester_id: @sk.semester_id, student_id: @klass_students.map(&:student_id))
          .index_by(&:student_id)
      else
        {}
      end
      @courses = @sk.courses.includes(:classroom, :time_slot).order(:seq).to_a
      # 手机端展示「全部课次已结束」标记
      @klass_ended = @courses.all?(&:started?)
      @attendance_by_cell = Attendance.where(
        course_id: @courses.map(&:id),
        klass_student_id: @klass_students.map(&:id)
      ).includes(:marked_by, :course, :klass_student)
        .index_by { |attendance| [ attendance.course_id, attendance.klass_student_id ] }
      set_makeup_source_context
      @next_semester = if SemesterWritePolicy.operational?(@sk.semester)
        @sk.semester.related_next_semester
      end
      # 下学期排班状态以预留记录上的下学期班级 id（semester_klass_id）为准，缴费标记一并取出；
      # 没有预留记录的学员（如直接进班）不显示预留 / 缴费状态
      @reservation_status_by_student_id = if @next_semester
        Reservation.where(
          semester_id: @next_semester.id,
          subject_id: @sk.subject_id,
          student_id: @klass_students.map(&:student_id)
        ).pluck(:student_id, :paid, :semester_klass_id).to_h do |student_id, paid, semester_klass_id|
          [ student_id, { paid: paid, placed: semester_klass_id.present? } ]
        end
      else
        {}
      end
      @reserved_student_ids = @reservation_status_by_student_id.keys
      @reserve_grade_ids = reserve_grade_ids
      @reserve_grades = Grade.where(id: @reserve_grade_ids).order(:level).to_a
      @reserve_default_grade = @reserve_grades.find { |grade| grade.level == @sk.grade.level + 1 } || @sk.grade
      @reserve_teachers = @sk.campuse.teachers.active.where(subject_id: @sk.subject_id).order(:name).to_a
      set_transfer_context(student_ids: @klass_students.map(&:student_id))
      @transfer_target_counts = KlassStudent.active.where(
        semester_klass_id: @transfer_target_klasses.map(&:id), status: "in"
      ).group(:semester_klass_id).count
    end

    # 考勤表学员列标签：纯新 / 回流按 GradeReport 学期口径，
    # 老生 = 上学期读同科目，拓科 = 上学期在读但上学期未读本班科目；同一学员只取一个标签
    def student_category_tags_by_student_id
      student_ids = @klass_students.map(&:student_id)
      student_ids |= MakeupAttendance.where(semester_klass_id: @sk.id).distinct.pluck(:student_id)
      student_ids.uniq!
      return {} if student_ids.empty?

      category_ids = GradeReport.new(
        campuse: @sk.campuse, grade_ids: [ @sk.grade_id ],
        semester_id: @sk.semester_id, apply_exclusions: false
      ).category_student_ids
      previous_semester = @sk.semester.related_previous_semester
      previous_student_ids = Set.new
      old_ids = Set.new
      if previous_semester
        previous_rows = KlassStudent.active
          .joins(:semester_klass)
          .where(
            semester_klasses: {
              campuse_id: @sk.campuse_id,
              semester_id: previous_semester.id
            },
            student_id: student_ids,
            status: "in"
          )
          .pluck("semester_klasses.subject_id", :student_id)
        previous_student_ids = previous_rows.map(&:last).to_set
        old_ids = previous_rows.filter_map { |subject_id, student_id|
          student_id if subject_id == @sk.subject_id
        }.to_set
      end

      student_ids.index_with do |student_id|
        if category_ids[:new].include?(student_id)
          [ :new ]
        elsif category_ids[:return].include?(student_id)
          [ :return ]
        elsif old_ids.include?(student_id)
          [ :old ]
        elsif previous_student_ids.include?(student_id)
          [ :expand ]
        else
          []
        end
      end
    end

    # 源班视角：哪些课次已被学员在外班补课，用于在缺课格上显示「外补」标记
    def set_makeup_source_context
      @makeup_by_source_cell = MakeupAttendance
        .where(source_semester_klass_id: @sk.id)
        .where.not(source_course_id: nil)
        .includes(:semester_klass, :course)
        .group_by { |record| [ record.source_course_id, record.student_id ] }
    end

    # 考勤格下拉共用：班级页一次传全班学员，单格流式替换只传当前学员
    def set_transfer_context(student_ids:)
      @courses ||= @sk.courses.order(:seq).to_a
      @klass_ended = @courses.all?(&:started?)
      # 同年级班级共享：转班目标包含该年级内所有班级，不再只看自己的归属
      transfer_scope = @sk.semester.semester_klasses
        .where(campuse_id: @sk.campuse_id, grade_id: @sk.grade_id)
      @transfer_target_klasses = transfer_scope
        .where.not(id: @sk.id)
        .includes(:subject, :teacher)
        .to_a
        .sort_by(&:display_order_key)
      # 学员已在的目标班：在班 / 曾退课的班级隐藏，避免重复转入；转出状态的班级保留可选，
      # 用于在转入班反向转出回原班
      @enrolled_target_ids_by_student = KlassStudent
        .active
        .where(semester_klass_id: @transfer_target_klasses.map(&:id), status: %i[in out], student_id: student_ids)
        .pluck(:student_id, :semester_klass_id)
        .group_by(&:first)
        .transform_values { |pairs| pairs.map(&:last) }
    end

    def reserve_grade_ids
      ids = [ @sk.grade_id ]
      next_grade = @sk.campuse.grades.find_by(level: @sk.grade.level + 1)
      ids << next_grade.id if next_grade
      ids
    end
end
