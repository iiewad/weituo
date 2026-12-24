class Admin::StudentMergesController < AdminController
  before_action -> { require_capability!(:manage_students, message: "无权限合并学员") }

  RETURN_LIST_KEYS = %w[
    from filter manager communication_score attendance_status
    contact_status intention
  ].freeze

  def new
    @target = editable_students_scope.find(params[:target_student_id])
    @candidates = StudentMergeService.candidates_for(@target, scope: editable_students_scope)
    @return_params = return_params
  end

  def preview
    @target, @source = load_pair
    @preview = StudentMergeService.preview(source: @source, target: @target)
    @return_params = return_params
  end

  def create
    @target, @source = load_pair
    @return_params = return_params

    unless ActiveModel::Type::Boolean.new.cast(params[:confirmed])
      redirect_to preview_admin_student_merges_path(pair_params.merge(@return_params)),
        alert: "请先勾选确认已核对合并内容"
      return
    end

    result = StudentMergeService.merge!(source: @source, target: @target, actor: Current.user)
    case result.status
    when :ok
      redirect_to after_merge_path, notice: success_message(result)
    when :blocked
      @preview = result.preview
      flash.now[:alert] = "合并未执行：仍存在冲突，请先处理下列冲突项后重新预览"
      render :preview, status: :unprocessable_entity
    when :stale
      redirect_to preview_admin_student_merges_path(pair_params.merge(@return_params)), alert: result.message
    else
      redirect_to new_admin_student_merge_path(target_student_id: params[:target_student_id], **@return_params),
        alert: result.message
    end
  end

  private
    def editable_students_scope
      access.editable_students(Student).active
    end

    def load_pair
      target = editable_students_scope.find(params[:target_student_id])
      source = editable_students_scope.find(params[:source_student_id])
      [ target, source ]
    end

    def pair_params
      { target_student_id: params[:target_student_id], source_student_id: params[:source_student_id] }
    end

    def return_params
      list = params.slice(*RETURN_LIST_KEYS).to_unsafe_h.symbolize_keys.compact_blank
      q = params[:q]
      q = q.to_unsafe_h if q.respond_to?(:to_unsafe_h)
      list[:q] = q if q.present?
      list
    end

    def after_merge_path
      list_params = @return_params.except(:from)
      case @return_params[:from]
      when "follow_up" then admin_student_follow_ups_path(list_params)
      when "duplicates" then admin_duplicate_students_path(list_params)
      else admin_students_path(list_params)
      end
    end

    def success_message(result)
      source = result.preview.source
      target = result.preview.target
      "已将「#{source.identity_label}」合并至「#{target.identity_label}」，原档案已进入已删除并标记为已合并"
    end
end
