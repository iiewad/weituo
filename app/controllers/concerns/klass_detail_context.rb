# 班级考勤矩阵的行渲染上下文：show 与考勤行流式替换共用，调用前需先设置 @sk。
module KlassDetailContext
  extend ActiveSupport::Concern

  private
    def set_klass_row_context
      @klass_students = @sk.klass_students
        .includes(student: [ :grade, :day_school ], transfer_source_klass: [ :grade, :subject ])
        .to_a
      @courses = @sk.courses.order(:seq).to_a
      # 全部课次结课（都已有开课日期）后才提供「标记为转入 / 转出」的考勤修正入口
      @klass_ended = @courses.all?(&:started?)
      @attendance_by_cell = Attendance.where(
        course_id: @courses.map(&:id),
        klass_student_id: @klass_students.map(&:id)
      ).includes(:marked_by, :course, :klass_student)
        .index_by { |attendance| [ attendance.course_id, attendance.klass_student_id ] }
      @next_semester = @sk.semester.related_next_semester
      # 「下学期已就读」只查一次，reserve_students 直接复用
      @placed_student_ids = @sk.next_semester_placed_student_ids(next_semester: @next_semester)
      @reserved_student_ids = @sk.reserve_students(
        next_semester: @next_semester, placed_student_ids: @placed_student_ids
      ).map(&:id)
      @reservations_by_student_id = if @next_semester
        Reservation.where(semester_id: @next_semester.id, subject_id: @sk.subject_id, student_id: @klass_students.map(&:student_id))
          .includes(
            :grade, :teacher, :semester_klass,
            source_semester_klass: :grade,
            student: { campuse: :grades }
          ).index_by(&:student_id)
      else
        {}
      end
      @reserve_grade_ids = reserve_grade_ids
      @reserve_grades = Grade.where(id: @reserve_grade_ids).order(:level).to_a
      @reserve_default_grade = @reserve_grades.find { |grade| grade.level == @sk.grade.level + 1 } || @sk.grade
      @reserve_teachers = @sk.campuse.teachers.active.where(subject_id: @sk.subject_id).order(:name).to_a
      set_transfer_context(student_ids: @klass_students.map(&:student_id))
      @transfer_target_counts = KlassStudent.active.where(
        semester_klass_id: @transfer_target_klasses.map(&:id), status: "in"
      ).group(:semester_klass_id).count
    end

    # 考勤格下拉共用：班级页一次传全班学员，单格流式替换只传当前学员
    def set_transfer_context(student_ids:)
      @courses ||= @sk.courses.order(:seq).to_a
      @klass_ended = @courses.all?(&:started?)
      transfer_scope = @sk.semester.semester_klasses
        .where(campuse_id: @sk.campuse_id, grade_id: @sk.grade_id)
      transfer_scope = transfer_scope.where(
        id: SemesterKlass.owned_by_grade_director(Current.user.id).select(:id)
      ) if grade_director?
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
