class Admin::SemesterSchedulingController < AdminController
  before_action :require_scheduling_context
  before_action -> { require_capability!(:manage_klasses, message: "无权限访问学期交替排课") },
                only: [ :show, :preview_reschedule, :batch_reschedule ]
  before_action -> { require_capability!(:manage_klasses, message: "无权限访问学期交替排课") },
                only: [ :preview_copy, :batch_copy ]
  before_action -> { require_capability!(:copy_klass, message: "无权限批量复制班级") },
                only: [ :preview_copy, :batch_copy ]
  before_action -> { require_capability!(:view_reservations, message: "无权限访问学期交替排课") },
                only: [ :preview_placement, :batch_placement ]
  before_action -> { require_capability!(:generate_reservation_classes, message: "无权限安置预留学员") },
                only: [ :preview_placement, :batch_placement ]
  before_action -> { require_capability!(:manage_reserve_setting, message: "无权限保存预留率阈值") },
                only: [ :update_threshold ]
  before_action :ensure_next_semester, unless: -> { action_name == "show" }

  # 工作台首页：固定「当前学期 → 下一学期」，只读班级池与预留率；所有写操作走下方 preview/batch 端点
  def show
    prepare_workspace(step: normalized_step || "classes")
    render :show
  end

  # 保存校区持久化预留率阈值（0..100 整数，仅 manage_reserve_setting）
  def update_threshold
    raw = params[:threshold].presence || params.dig(:campuse, :reserve_rate_threshold)
    value = parse_threshold(raw)
    if value.nil?
      redirect_to admin_semester_scheduling_path, alert: "预留率阈值需为 0-100 的整数"
      return
    end

    if Current.campuse.update(reserve_rate_threshold: value)
      ahoy.track "保存预留率阈值", campuse_id: Current.campuse.id, threshold: value, channel: analytics_channel
      redirect_to admin_semester_scheduling_path, notice: "预留率阈值已保存：≥ #{value}%"
    else
      redirect_to admin_semester_scheduling_path, alert: "预留率阈值保存失败：#{Current.campuse.errors.full_messages.join("；")}"
    end
  end

  # 批量复制预览：不写库，渲染计划、拒绝原因、序号冲突与教师/教室冲突
  def preview_copy
    plan = build_copy_plan
    prepare_workspace(step: "copy")
    assign_copy_preview(plan)
    flash.now[:alert] = copy_preview_alert(plan) if plan.blocking?
    render :show
  rescue ActiveRecord::RecordNotFound
    head :not_found
  end

  # 批量复制执行：整批单事务；业务性跳过不回滚，班级级校验/异常整批回滚
  def batch_copy
    plan = build_copy_plan
    if plan.blocking?
      prepare_workspace(step: "copy")
      assign_copy_preview(plan)
      flash.now[:alert] = "无法执行批量复制：#{copy_preview_alert(plan)}"
      render :show, status: :unprocessable_entity
      return
    end

    result = copy_service.execute(plan)
    track_batch_copy(plan, result)
    message = copy_result_notice(result)
    redirect_to admin_semester_scheduling_path, flash: result.conflict_count.positive? ? { warning: message } : { notice: message }
  rescue ActiveRecord::RecordNotFound
    head :not_found
  rescue SemesterScheduling::CopyService::BlockedError => e
    redirect_to admin_semester_scheduling_path, alert: "无法执行批量复制：#{e.message}"
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::StatementInvalid, ActiveRecord::ActiveRecordError => e
    redirect_to admin_semester_scheduling_path, alert: "批量复制失败，已整批回滚：#{e.message}"
  end

  # 重排预览：只涉及 time_slot_id / classroom_id / day_type；列冲突与校历影响说明
  def preview_reschedule
    submission = reschedule_submission_params
    plan = build_reschedule_plan(submission)
    prepare_workspace(step: "reschedule")
    assign_reschedule_preview(plan, submission)
    flash.now[:alert] = plan.blocking_reasons.join("；") if plan.blocking?
    render :show
  rescue ActiveRecord::RecordNotFound
    head :not_found
  end

  # 重排执行：整批单事务，按班级 id 排序 update!；学员冲突硬拦截，教师/教室冲突需勾选覆盖
  def batch_reschedule
    submission = reschedule_submission_params
    plan = build_reschedule_plan(submission)
    if plan.blocking?
      prepare_workspace(step: "reschedule")
      assign_reschedule_preview(plan, submission)
      flash.now[:alert] = "无法执行批量重排：#{plan.blocking_reasons.join("；")}"
      render :show, status: :unprocessable_entity
      return
    end

    result = reschedule_service.execute(plan)
    track_batch_reschedule(result)
    redirect_to admin_semester_scheduling_path, notice: reschedule_result_notice(result)
  rescue ActiveRecord::RecordNotFound
    head :not_found
  rescue SemesterScheduling::RescheduleService::BlockedError => e
    redirect_to admin_semester_scheduling_path, alert: "无法执行批量重排：#{e.message}"
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::StatementInvalid, ActiveRecord::ActiveRecordError => e
    redirect_to admin_semester_scheduling_path, alert: "批量重排失败，已整批回滚：#{e.message}"
  end

  # 安置预览：按分组选择新建班 / 复制来的班，模拟入班并列出跳过原因
  def preview_placement
    plan = build_placement_plan
    prepare_workspace(step: "placement")
    assign_placement_preview(plan)
    flash.now[:alert] = placement_preview_alert(plan) if plan.blocking?
    render :show
  rescue ActiveRecord::RecordNotFound
    head :not_found
  end

  # 安置执行：整批单事务；年级不符学员跳过并保持 pending，时段冲突一并加入并提示，班级级失败整批回滚
  def batch_placement
    plan = build_placement_plan
    if plan.blocking?
      prepare_workspace(step: "placement")
      assign_placement_preview(plan)
      flash.now[:alert] = "无法执行批量安置：#{placement_preview_alert(plan)}"
      render :show, status: :unprocessable_entity
      return
    end

    result = placement_service.execute(plan)
    track_batch_placement(result)
    message = placement_result_notice(result)
    redirect_to admin_semester_scheduling_path, flash: result.conflict_count.positive? ? { warning: message } : { notice: message }
  rescue ActiveRecord::RecordNotFound
    head :not_found
  rescue SemesterScheduling::PlacementService::UnauthorizedGenre => e
    redirect_to admin_semester_scheduling_path, alert: "无权操作该班型的班级：#{e.message}"
  rescue SemesterScheduling::PlacementService::BlockedError => e
    redirect_to admin_semester_scheduling_path, alert: "无法执行批量安置：#{e.message}"
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::StatementInvalid, ActiveRecord::ActiveRecordError => e
    redirect_to admin_semester_scheduling_path, alert: "批量安置失败，已整批回滚：#{e.message}"
  end

  private
    def require_scheduling_context
      @source_semester = Current.semester
      @target_semester = @source_semester&.related_next_semester
    end

    # 无下一学期时固定上下文无法成立：非 show 动作直接回到空态页
    def ensure_next_semester
      return if @target_semester.present?

      redirect_to admin_semester_scheduling_path, alert: "当前学期没有下一学期，无法使用学期交替排课，请先在学期管理中创建下一学期"
    end

    def normalized_step
      params[:step].presence_in(%w[classes copy reschedule placement])
    end

    def valid_threshold_or_persisted(raw)
      persisted = Current.campuse.reserve_rate_threshold
      return { value: persisted, temporary: false, invalid: false } if raw.blank?

      value = parse_threshold(raw)
      if value.nil?
        { value: persisted, temporary: false, invalid: true }
      else
        { value: value, temporary: value != persisted, invalid: false }
      end
    end

    def parse_threshold(raw)
      str = raw.to_s.strip
      return nil unless str.match?(/\A\d+\z/)

      value = str.to_i
      value.between?(0, 100) ? value : nil
    end

    def threshold_state
      @threshold_state ||= valid_threshold_or_persisted(params[:threshold])
    end

    def effective_threshold
      threshold_state[:value]
    end

    def copy_service
      @copy_service ||= SemesterScheduling::CopyService.new(
        campuse: Current.campuse, user: Current.user, access: access,
        target_semester: @target_semester, source_semester: @source_semester
      )
    end

    def reschedule_service
      @reschedule_service ||= SemesterScheduling::RescheduleService.new(
        campuse: Current.campuse, access: access, semester: @target_semester
      )
    end

    def placement_service
      @placement_service ||= SemesterScheduling::PlacementService.new(
        campuse: Current.campuse, user: Current.user, access: access,
        target_semester: @target_semester, source_semester: @source_semester
      )
    end

    # 组装工作台展示数据：班级池、预留率、复制/重排/安置各步骤数据
    def prepare_workspace(step:)
      @step = step
      @threshold = effective_threshold
      @persisted_threshold = Current.campuse.reserve_rate_threshold
      @threshold_temporary = threshold_state[:temporary]
      @threshold_invalid = threshold_state[:invalid]
      if @threshold_invalid
        flash.now[:alert] ||= "预留率阈值需为 0-100 的整数，已按校区设置 #{@persisted_threshold}% 显示"
      end
      @can_save_threshold = access.can?(:manage_reserve_setting)
      @weekend_semester = @target_semester&.weekend? || false

      load_source_pool if @target_semester.present?
      load_reschedule_klasses if @target_semester.present?
      load_placement_workspace if @target_semester.present?
    end

    def load_source_pool
      @threshold ||= effective_threshold
      scope = visible_klasses(
        SemesterKlass.where(campuse_id: Current.campuse.id, semester_id: @source_semester.id)
      )
      @source_klasses = scope.includes(:semester, :grade, :subject, :teacher, :classroom, :time_slot, :campuse)
        .to_a
        .sort_by { |klass| [ klass.grade.level, klass.subject_id, *klass.display_order_key, klass.id ] }

      # 临时阈值全局覆盖；否则按年级 / 科目 / 班型维度规则取每班阈值，未命中回落 @threshold
      @reserve_rule_count = ReserveRateRule.where(campuse_id: Current.campuse.id, semester_id: @source_semester.id).count
      rule_thresholds = @threshold_temporary ? {} :
        ReserveRateRule.threshold_map(campuse: Current.campuse, semester: @source_semester, klasses: @source_klasses)
      @rate_query = SemesterScheduling::RateQuery.new(
        campuse: Current.campuse, source_semester: @source_semester,
        target_semester: @target_semester, klasses: @source_klasses,
        threshold: @threshold, thresholds: rule_thresholds
      )
      @rate_by_id = @rate_query.results
      @copied_klass_by_source_id = SemesterKlass.where(
        semester_id: @target_semester.id, campuse_id: Current.campuse.id,
        source_semester_klass_id: @source_klasses.map(&:id)
      ).order(:id).to_a.each_with_object({}) do |klass, memo|
        memo[klass.source_semester_klass_id] ||= klass
      end
      @source_copy_ids = SemesterKlass.where(
        semester_id: @target_semester.id, campuse_id: Current.campuse.id,
        source_semester_klass_id: @source_klasses.map(&:id)
      ).pluck(:source_semester_klass_id).to_set

      @all_pool_rows = @source_klasses.map do |klass|
        {
          klass: klass,
          rate: @rate_by_id.fetch(klass.id),
          copied_klass: @copied_klass_by_source_id[klass.id]
        }
      end
      @pool_by_source_id = @all_pool_rows.index_by { |row| row[:klass].id }

      @filter_grades = Current.campuse.grades.where(id: allowed_grade_ids).order(:level)
      @filter_subjects = Current.campuse.subjects.order(:id)
      @filter_genres = SemesterKlass::GENRE_MAP
      @filter_teachers = @source_klasses.filter_map(&:teacher).uniq.sort_by(&:name)
      @teacher_options_by_subject = Current.campuse.teachers.includes(:subject).order(:name)
        .to_a.group_by(&:subject_id)
      @filters = {
        grade_id: params[:filter_grade_id].presence,
        subject_id: params[:filter_subject_id].presence,
        genre: params[:filter_genre].presence,
        phase: params[:filter_phase].presence,
        teacher_id: params[:filter_teacher_id].presence,
        rate_filter: params[:rate_filter].presence_in(%w[qualified unqualified]) || "all"
      }
      @pool_rows = filter_pool_rows(@all_pool_rows)
      @qualified_count = @all_pool_rows.count { |row| row[:rate].qualified }
      @below_threshold_count = @all_pool_rows.count { |row| !row[:rate].qualified && row[:rate].active_count.positive? }
      @zero_active_count = @all_pool_rows.count { |row| row[:rate].zero_active? }

      selected_copy_ids = selected_copy_source_ids
      @selected_copy_ids = selected_copy_ids
      @selected_copy_rows = selected_copy_ids.filter_map { |id| @pool_by_source_id[id] }
      @copy_select_all_qualified = truthy_param?(params[:select_all_qualified])
      @copy_submitted = params[:copy_submitted].present?
    end

    def filter_pool_rows(rows)
      rows.select do |row|
        klass = row[:klass]
        rate = row[:rate]
        next false if @filters[:grade_id].present? && klass.grade_id.to_s != @filters[:grade_id].to_s
        next false if @filters[:subject_id].present? && klass.subject_id.to_s != @filters[:subject_id].to_s
        next false if @filters[:genre].present? && klass.genre != @filters[:genre]
        next false if @filters[:phase].present? && klass.phase.to_s != @filters[:phase].to_s
        next false if @filters[:teacher_id].present? && klass.teacher_id.to_s != @filters[:teacher_id].to_s
        next false if @filters[:rate_filter] == "qualified" && !rate.qualified
        next false if @filters[:rate_filter] == "unqualified" && (rate.qualified || rate.zero_active?)

        true
      end
    end

    def selected_copy_source_ids
      ids = Array(params[:copy_source_ids]).reject(&:blank?)
      ids = Array(params[:source_klass_ids]).reject(&:blank?) if ids.empty?
      ids = Array(params[:klass_ids]).reject(&:blank?) if ids.empty?
      if truthy_param?(params[:select_all_qualified])
        return qualified_source_ids
      end

      ids.map(&:to_i).select(&:positive?).uniq.select { |id| @pool_by_source_id.key?(id) }
    end

    def qualified_source_ids
      @all_pool_rows.select { |row| row[:rate].qualified }.map { |row| row[:klass].id }
    end

    def load_reschedule_klasses
      @reschedule_klasses = visible_klasses(
        SemesterKlass.where(campuse_id: Current.campuse.id, semester_id: @target_semester.id)
      ).includes(:semester, :grade, :subject, :teacher, :classroom, :time_slot, :campuse)
        .to_a
        .sort_by { |klass| [ klass.grade.level, klass.subject_id, *klass.display_order_key, klass.id ] }
      @reschedule_klass_ids = @reschedule_klasses.map(&:id).to_set
      @resource_classrooms = Current.campuse.classrooms.order(:id)
      @resource_time_slots = Current.campuse.time_slots.order(:id)
      @reschedule_active_counts = KlassStudent.active.where(
        semester_klass_id: @reschedule_klasses.map(&:id), status: "in"
      ).group(:semester_klass_id).count
    end

    def load_placement_workspace
      @unqualified_source_ids = @all_pool_rows.reject { |row| row[:rate].qualified }.map { |row| row[:klass].id }
      @all_source_pool_ids = @all_pool_rows.map { |row| row[:klass].id }
      @show_qualified_pending = truthy_param?(params[:show_qualified])
      source_ids = @show_qualified_pending ? @all_source_pool_ids : @unqualified_source_ids
      source_klasses = @source_klasses.select { |klass| source_ids.include?(klass.id) }

      @copied_placement_klasses = placement_service.selectable_copied_klasses
      pending = placement_service.pending_reservations_for(source_klasses).order(:id).to_a
      @placement_groups = pending.group_by(&:group_key_string).map do |key, group|
        sample = group.first
        {
          key: key,
          label: SemesterScheduling::PlacementService.group_label(sample),
          sample: sample,
          reservations: group.sort_by(&:id),
          suggestion: placement_service.suggestion_for(group, @copied_placement_klasses),
          copied_options: @copied_placement_klasses.select do |klass|
            klass.grade_id == sample.grade_id && klass.subject_id == sample.subject_id
          end
        }
      end
      @placement_teachers_by_subject = Current.campuse.teachers.active.includes(:subject).order(:name)
        .to_a.group_by(&:subject_id)

      @generated_reservations = @access.visible_reservations
        .where(semester_id: @target_semester.id, source_semester_klass_id: @all_source_pool_ids)
        .generated
        .includes(:student, :source_semester_klass, semester_klass: [ :grade, :subject ])
        .order(:id).to_a
      @placement_submitted = params[:placement_submitted].present?
      @placement_known_keys = @placement_groups.map { |group| group[:key] }.to_set
    end

    # ---------- 预览提交参数 ----------

    def copy_params
      source_ids = Array(params[:source_klass_ids]).reject(&:blank?).map(&:to_i).select(&:positive?).uniq
      source_ids = Array(params[:klass_ids]).reject(&:blank?).map(&:to_i).select(&:positive?).uniq if source_ids.empty?
      source_ids = qualified_source_ids if truthy_param?(params[:select_all_qualified]) && @target_semester.present?
      scope = params[:student_scope].to_s == "paid" ? "paid" : "all"
      unified = normalize_plain_hash(params[:unified])
      unified = unified.merge(flat_unified_fields("unified_")) if unified.empty?
      overrides = normalize_override_params(params[:overrides])
      {
        source_ids: source_ids,
        student_scope: scope,
        unified: unified,
        overrides: overrides,
        override_conflicts: truthy_param?(params[:override_conflicts])
      }
    end

    def build_copy_plan
      load_source_pool if @all_pool_rows.nil? && @target_semester.present?
      submission = copy_params
      @copy_submission_params = submission
      copy_service.build_plan(
        source_ids: submission[:source_ids], student_scope: submission[:student_scope],
        unified: submission[:unified], overrides: submission[:overrides],
        override_conflicts: submission[:override_conflicts]
      )
    end

    def reschedule_submission_params
      changes = normalize_changes_params(params[:changes])
      klass_ids = Array(params[:klass_ids]).reject(&:blank?).map(&:to_i).select(&:positive?).uniq
      klass_ids = changes.keys.map(&:to_i).select(&:positive?).uniq if klass_ids.empty? && changes.any?
      unified = normalize_plain_hash(params[:unified])
      unified = unified.merge(flat_unified_fields("unified_")) if unified.empty?
      {
        klass_ids: klass_ids,
        unified: unified,
        changes: changes,
        override_conflicts: truthy_param?(params[:override_conflicts])
      }
    end

    def build_reschedule_plan(submission)
      reschedule_service.build_plan(
        klass_ids: submission[:klass_ids], unified: submission[:unified],
        changes: submission[:changes], override_conflicts: submission[:override_conflicts]
      )
    end

    def placement_params
      reservation_ids = Array(params[:reservation_ids]).reject(&:blank?).map(&:to_i).select(&:positive?).uniq
      groups = normalize_override_params(params[:groups], fields: %w[
        target_type klass_id grade_id genre phase times teacher_id classroom_id time_slot_id day_type
      ])
      {
        reservation_ids: reservation_ids,
        groups: groups,
        override_conflicts: truthy_param?(params[:override_conflicts])
      }
    end

    def build_placement_plan
      submission = placement_params
      @placement_submission_params = submission
      placement_service.build_plan(
        reservation_ids: submission[:reservation_ids], groups: submission[:groups],
        override_conflicts: submission[:override_conflicts]
      )
    end

    # ---------- 预览赋值与视图提交参数 ----------

    def assign_copy_preview(plan)
      @copy_preview = plan
      submission = @copy_submission_params || copy_params
      @copy_submission = {
        source_ids: plan.selected_source_ids.presence || submission[:source_ids],
        student_scope: plan.student_scope,
        unified: plan.unified,
        overrides: plan.overrides
      }
    end

    def assign_reschedule_preview(plan, submission)
      @reschedule_preview = plan
      @reschedule_submission = {
        klass_ids: plan.selected_klass_ids.presence || submission[:klass_ids],
        unified: submission[:unified],
        changes: submission[:changes]
      }
    end

    def assign_placement_preview(plan)
      @placement_preview = plan
      groups = plan.groups.each_with_object({}) do |group, memo|
        if group[:target_type] == :copied
          memo[group[:key]] = {
            "target_type" => "copied", "klass_id" => group[:copied_klass]&.id.to_s
          }
        else
          memo[group[:key]] = {
            "target_type" => "new",
            "grade_id" => group[:grade]&.id.to_s,
            "genre" => group[:genre].to_s,
            "phase" => group[:phase].to_s,
            "times" => group[:times].to_s,
            "teacher_id" => group[:teacher]&.id.to_s,
            "classroom_id" => group[:classroom]&.id.to_s,
            "time_slot_id" => group[:time_slot]&.id.to_s,
            "day_type" => group[:day_type].to_s
          }
        end
      end
      @placement_submission = {
        reservation_ids: plan.groups.flat_map { |group| group[:reservations].map(&:id) }.uniq.sort,
        groups: groups
      }
    end

    # ---------- 提示文案 / ahoy ----------

    def copy_preview_alert(plan)
      if plan.selected_source_ids.empty?
        "请先选择要复制的班级"
      else
        plan.blocking_reasons.join("；")
      end
    end

    def copy_result_notice(result)
      skipped = result.grade_skipped_count + result.failed_count
      parts = [ "批量复制完成：新建 #{result.created_count} 个班", "增量补充 #{result.incremental_count} 个班", "入班 #{result.enrolled_count} 人" ]
      parts << "跳过 #{skipped} 人" if skipped.positive?
      parts << "年级不符 #{result.grade_skipped_count} 人" if result.grade_skipped_count.positive?
      parts << "时段冲突 #{result.conflict_count} 人（已一并加入，请后续手动调整）" if result.conflict_count.positive?
      parts << "同科目提示 #{result.same_subject_names.size} 人" if result.same_subject_names.any?
      parts << "未加入 #{result.failed_count} 人" if result.failed_count.positive?
      parts << "已确认覆盖 #{result.override_conflicts.size} 条教师/教室冲突" if result.override_conflicts.any?
      parts.join("，")
    end

    def reschedule_result_notice(result)
      parts = [ "批量重排完成：已调整 #{result.changed_count} 个班级" ]
      if result.day_type_unstarted_count.positive? || result.day_type_started_count.positive?
        parts << "上课日变更涉及 #{result.day_type_unstarted_count} 个未开课次按新校历开课"
      end
      parts << "已确认覆盖 #{result.override_conflicts.size} 条教师/教室冲突" if result.override_conflicts.any?
      parts.join("，")
    end

    def placement_preview_alert(plan)
      if plan.selected_reservation_ids.empty?
        "请先选择待分班的预留学员"
      else
        plan.blocking_reasons.join("；")
      end
    end

    def placement_result_notice(result)
      skipped = result.grade_skipped_count + result.failed_count
      parts = [ "安置完成：新安置 #{result.placed_count} 人", "目标班 #{result.targets.size} 个" ]
      parts << "跳过 #{skipped} 人" if skipped.positive?
      parts << "年级不符 #{result.grade_skipped_count} 人" if result.grade_skipped_count.positive?
      parts << "时段冲突 #{result.conflict_count} 人（已一并加入，请后续手动调整）" if result.conflict_count.positive?
      parts << "同科目提示 #{result.same_subject_names.size} 人" if result.same_subject_names.any?
      parts << "未加入 #{result.failed_count} 人" if result.failed_count.positive?
      parts << "已确认覆盖 #{result.override_conflicts.size} 条教师/教室冲突" if result.override_conflicts.any?
      parts.join("，")
    end

    def track_batch_copy(plan, result)
      skipped_count = result.grade_skipped_count + result.failed_count
      ahoy.track "批量复制班级",
        source_klass_ids: result.source_klasses.map(&:id),
        target_klass_ids: result.target_klass_ids,
        created_count: result.created_count,
        incremental_count: result.incremental_count,
        enrolled_count: result.enrolled_count,
        new_enrolled_count: result.new_enrolled_count,
        incremental_added_count: result.incremental_added_count,
        skipped_count: skipped_count,
        grade_skipped_count: result.grade_skipped_count,
        conflict_count: result.conflict_count,
        conflict_labels: result.conflict_labels,
        failed_count: result.failed_count,
        same_subject_names: result.same_subject_names,
        student_scope: plan.student_scope,
        unified: plan.unified,
        overrides: plan.overrides,
        override_conflicts: result.override_conflicts,
        source_semester_id: @source_semester.id,
        target_semester_id: @target_semester.id,
        channel: analytics_channel
    end

    def track_batch_reschedule(result)
      changes = result.items.map do |item|
        {
          klass_id: item[:klass_id],
          klass_name: item[:klass_name],
          before: item[:before],
          after: item[:after],
          changed_fields: item[:changed_fields].map(&:to_s)
        }
      end
      ahoy.track "批量重排",
        klass_ids: result.items.map { |item| item[:klass_id] },
        changes: changes,
        changed_count: result.changed_count,
        override_conflicts: result.override_conflicts,
        day_type_unstarted_count: result.day_type_unstarted_count,
        day_type_started_count: result.day_type_started_count,
        semester_id: @target_semester.id,
        channel: analytics_channel
    end

    def track_batch_placement(result)
      skipped_count = result.grade_skipped_count + result.failed_count
      ahoy.track "安置预留学员",
        source_klass_ids: result.source_klass_ids,
        targets: result.targets,
        target_types: result.targets.map { |target| target[:type] }.uniq,
        target_klass_ids: result.targets.map { |target| target[:klass_id] },
        reservation_ids: result.reservation_ids,
        placed_count: result.placed_count,
        skipped_count: skipped_count,
        grade_skipped_count: result.grade_skipped_count,
        conflict_count: result.conflict_count,
        conflict_labels: result.conflict_labels,
        same_subject_count: result.same_subject_count,
        same_subject_names: result.same_subject_names,
        failed_count: result.failed_count,
        override_conflicts: result.override_conflicts,
        source_semester_id: @source_semester.id,
        target_semester_id: @target_semester.id,
        channel: analytics_channel
    end

    # ---------- 参数规整 ----------

    def truthy_param?(value)
      %w[1 true on yes].include?(value.to_s)
    end

    def normalize_plain_hash(raw)
      hash = if raw.respond_to?(:to_unsafe_h)
        raw.to_unsafe_h
      elsif raw.is_a?(Hash)
        raw
      else
        {}
      end
      hash.each_with_object({}) do |(key, value), memo|
        next if value.nil? || value.to_s.strip.empty?

        memo[key.to_s] = value.to_s.strip
      end
    end

    def flat_unified_fields(prefix)
      %w[classroom_id time_slot_id day_type].each_with_object({}) do |field, memo|
        value = params["#{prefix}#{field}"]
        memo[field] = value.to_s.strip if value.present?
      end
    end

    def normalize_override_params(raw, fields: nil)
      return {} if raw.blank?

      hash = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw
      return {} unless hash.is_a?(Hash)

      hash.each_with_object({}) do |(key, value), memo|
        next unless value.respond_to?(:to_unsafe_h) || value.is_a?(Hash)

        fields_hash = value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : value
        normalized = fields_hash.each_with_object({}) do |(field, field_value), inner|
          field_name = field.to_s
          next if fields && !fields.include?(field_name)
          next if field_value.nil? || field_value.to_s.strip.empty?

          inner[field_name] = field_value.to_s.strip
        end
        memo[key.to_s] = normalized if normalized.any?
      end
    end

    def normalize_changes_params(raw)
      normalize_override_params(raw, fields: %w[time_slot_id classroom_id day_type])
    end
end
