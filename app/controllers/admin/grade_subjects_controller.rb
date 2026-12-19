class Admin::GradeSubjectsController < AdminController
  before_action -> { require_capability!(:manage_grade_subjects) }
  before_action :resolve_semester

  def index
    @calendar_editable = SemesterWritePolicy.preparable?(@semester)
    @grades = Current.campuse.grades.order(:level).to_a
    @subjects = Current.campuse.subjects.ordered.to_a
    @grade_subjects = current_grade_subjects
    @enabled = @grade_subjects.pluck(:grade_id, :subject_id)
    @times_by_combination = @grade_subjects.pluck(:grade_id, :subject_id, :times)
      .to_h { |grade_id, subject_id, times| [ "#{grade_id}-#{subject_id}", times ] }
    @class_counts = class_counts_by_combination
  end

  def sync
    unless SemesterWritePolicy.preparable?(@semester)
      redirect_to admin_grade_subjects_path(semester_id: @semester.id),
        alert: SemesterWritePolicy.message_for(@semester, requirement: :preparation)
      return
    end

    result = GradeSubject.sync_selection!(
      campuse: Current.campuse, semester: @semester,
      combinations: params[:combinations], times: params[:times]&.to_unsafe_h
    )

    message = "已更新 #{result[:added] + result[:removed]} 个年级科目组合"
    message += "，#{result[:blocked].size} 个组合已有班级，未取消" if result[:blocked].any?
    redirect_to admin_grade_subjects_path(semester_id: @semester.id), notice: message
  end

  private
    def resolve_semester
      @semester = if params[:semester_id].present?
        Current.campuse.semesters.find_by(id: params[:semester_id])
      else
        Current.semester
      end
      return if @semester

      redirect_to admin_semesters_path, alert: "学期不存在或不属于当前校区"
    end

    def current_grade_subjects
      Current.campuse.grade_subjects.where(semester_id: @semester.id)
    end

    def class_counts_by_combination
      SemesterKlass.where(semester_id: @semester.id)
        .group(:grade_id, :subject_id).count
    end
end
