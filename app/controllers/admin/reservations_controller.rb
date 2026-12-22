class Admin::ReservationsController < AdminController
  before_action -> { require_capability!(:view_reservations, message: "无权限访问该页面") }

  # 预留表：默认列出目标学期为下学期（当前学期续下学期）的预留；
  # view=carryover 时列出目标为当前学期的待分班预留（学期切换后带过来的待处理项）
  def index
    # 预留表固定展示「当前学期续下学期」的预留，不再提供目标学期筛选
    @source_semester = Current.semester
    @view = params[:view] == "carryover" ? "carryover" : "next"
    @carryover_count = @source_semester ? Reservation.pending.where(semester_id: @source_semester.id).count : 0
    @semester = @view == "carryover" ? @source_semester : @source_semester&.related_next_semester
    @semester_label = if @view == "carryover" && @source_semester
      "#{@source_semester.name} · 当前学期待处理"
    elsif @source_semester && @semester
      "#{@source_semester.name}续#{@semester.name}"
    end
    @grades = Current.campuse.grades.order(:level)
    @subjects = Current.campuse.subjects.order(:id)
    @teachers = Current.campuse.teachers.includes(:subject).order(:name)
    # 默认只看未入班（待分班）的预留，取消筛选或切换状态卡可查看全部 / 已进班
    @status = params[:status].presence_in(%w[pending generated all]) || "pending"

    @q = Reservation.ransack(params[:q])
    # 状态卡的数量只受其它筛选影响，不随状态切换变化
    base = visible_reservations.merge(@q.result)
    # 只列出目标学期为下学期的预留；没有下学期时为空
    base = @semester ? base.where(semester_id: @semester.id) : base.none
    @status_counts = {
      all: base.count,
      pending: base.pending.count,
      generated: base.generated.count
    }

    # 筛选项 = 下学期已配置的年级 / 科目 ∪ 当前可见预留里出现的取值：预留表为空时也有可选项，
    # 未授权的年级不出现在筛选栏；未配置下学期时退回本校区字典。
    option_scope = visible_reservations
    option_scope = @semester ? option_scope.where(semester_id: @semester.id) : option_scope.none
    configured = @semester ? Current.campuse.grade_subjects.where(semester_id: @semester.id) : GradeSubject.none
    grade_ids = configured.pluck(:grade_id).presence || Current.campuse.grades.ids
    subject_ids = configured.pluck(:subject_id).presence || Current.campuse.subjects.ids
    grade_ids = (grade_ids + option_scope.distinct.pluck(:grade_id)) & allowed_grade_ids
    grade_ids = allowed_grade_ids if grade_ids.empty?
    subject_ids = (subject_ids + option_scope.distinct.pluck(:subject_id)).uniq
    present_genres = option_scope.distinct.pluck(:genre)
    @filter_grades = Current.campuse.grades.where(id: grade_ids).order(:level)
    @filter_subjects = Current.campuse.subjects.where(id: subject_ids).order(:id)
    # 年级主任的班型筛选项限授权班型，但已出现的班型仍然保留
    @filter_genres = SemesterKlass::GENRE_MAP.select do |_, code|
      present_genres.include?(code) || !grade_director? || allowed_genre_codes.include?(code)
    end
    @filter_teachers = Current.campuse.teachers
      .where(id: option_scope.where.not(teacher_id: nil).select(:teacher_id))
      .includes(:subject).order(:name)

    scope = base.ordered_by_target
    scope = scope.pending if @status == "pending"
    scope = scope.generated if @status == "generated"

    # 源班级筛选来自班级页跳转；只在本校区可见班级里取名，避免跨校区或越权泄漏班级名
    @source_klass_id = reservation_source_klass_id
    @source_klass = @source_klass_id.present? ? campuse_klasses.find_by(id: @source_klass_id) : nil

    @selected_grade_ids = selected_filter_values(:grade_id_in)
    @selected_subject_ids = selected_filter_values(:subject_id_in)
    @selected_genres = selected_filter_values(:genre_in)
    @filter_active = params[:q].present? || params[:status].present?

    @reservations = scope
      .includes(
        :semester, :grade, :subject, :teacher, :source_semester,
        student: :grade,
        semester_klass: [ :grade, :subject, :teacher ],
        source_semester_klass: [ :grade, :subject ]
      )
      .page(params[:page])
    @sections = reservation_sections(@reservations)
    # 已进班预留对应的报名记录，用来展示每个学员进了哪个班、当前是否还在班
    @enrollments_by_reservation = generated_enrollments(@sections)
    # 预留未指定教师（或教师已存档）的分组，批量进班时在这里选
    @teachers_by_subject = @teachers.reject(&:archived?).group_by(&:subject_id)

    # 批量进班：当前页待分班预留的分组（含可调整的班级信息）与可加入的已有班级
    page_pending = @sections.select { |section| section[:kind] == :pending }.flat_map { |section| section[:records] }
    group_grades = page_pending.map(&:grade)
    # 保留分组自身的年级，避免年级主任打开批量进班时下拉静默落到第一个授权年级；
    # 越权年级由 batch_generate_klasses 的服务端校验拒绝
    @grade_options = (Current.user.grades_by_campuse(Current.campuse.id).order(:level).to_a | group_grades).sort_by(&:level)
    @batch_groups = page_pending.group_by(&:group_key).map do |_key, group|
      sample = group.first
      teacher = sample.teacher
      teacher = nil if teacher&.archived?
      {
        key: sample.group_key_string,
        label: batch_group_label(sample),
        semester_name: sample.semester.name,
        subject_name: sample.subject.name,
        grade_id: sample.grade_id,
        genre: sample.genre,
        phase: sample.phase,
        teacher_id: teacher&.id,
        teachers: @teachers_by_subject.fetch(sample.subject_id, []).select { |t| t.covers?(sample.grade_id, sample.genre) },
        times: configured_times(sample.semester, sample.grade, sample.subject)
      }
    end
    @batch_klasses = visible_klasses(SemesterKlass
      .where(campuse_id: Current.campuse.id,
             semester_id: page_pending.map(&:semester_id).uniq,
             subject_id: page_pending.map(&:subject_id).uniq))
      .includes(:semester, :subject, :grade, :teacher)
      .to_a
      .sort_by(&:display_order_key)
  end

  # 批量进班：把选中的待分班预留学员按分组生成新班级（generate），或加入已有班级（join）
  def batch_enroll
    back = admin_reservations_path(**index_params)
    ids = Array(params[:reservation_ids]).map(&:to_i).uniq.reject(&:zero?)
    reservations = visible_reservations.pending
      .where(id: ids)
      .includes(:student, :source_semester_klass, :semester, :grade, :subject, :teacher)
      .to_a

    if reservations.empty?
      redirect_to back, alert: "请先选择待分班的预留学员"
      return
    end

    unless ensure_preparable_reservations!(reservations, back: back)
      return
    end

    if params[:mode] == "join"
      batch_join_existing(reservations, back)
    else
      batch_generate_klasses(reservations, back)
    end
  end

  # 批量标记缴费：管理员把从 Excel 复制的一批姓名粘贴进来，按当前筛选范围匹配预留后统一标记
  def batch_paid
    return head :not_found unless access.admin?

    back = admin_reservations_path(**index_params)
    names = batch_paid_names
    if names.empty?
      redirect_to back, alert: "请粘贴需要标记的学员姓名，每行一个"
      return
    end

    paid = params[:paid].blank? || ActiveModel::Type::Boolean.new.cast(params[:paid])
    by_name = batch_paid_scope.includes(student: :grade).group_by do |reservation|
      reservation.student.name.to_s.strip
    end

    matched = []
    missing = []
    duplicated = []
    names.each do |name|
      records = by_name[name]
      if records.blank?
        missing << name
      else
        matched.concat(records)
        duplicated << name if records.size > 1
      end
    end
    matched.uniq!(&:id)

    state = paid ? "已缴费" : "未缴费"
    if matched.empty?
      redirect_to back, alert: batch_paid_alert(missing: names)
      return
    end

    changed = matched.select { |reservation| reservation.paid? != paid }
    Reservation.where(id: changed.map(&:id)).update_all(paid: paid, updated_at: Time.current) if changed.any?

    notice = "已按名单标记 #{matched.size} 名学员为#{state}"
    notice += "（#{changed.size} 条有变化）" if changed.size != matched.size
    notice += "（#{missing.size} 个姓名未匹配）" if missing.any?
    notice += "（#{duplicated.uniq.size} 个重名，已全部标记）" if duplicated.any?

    details = missing.map { |name| "未匹配：#{name}" }
    details += duplicated.uniq.map do |name|
      "重名：#{name}（已标记 #{by_name[name].size} 条）"
    end
    flash[:details_token] = FlashDetails.store(details) if details.any?

    redirect_to back, notice: notice
  end

  # 批量删除预留：仅超级管理员可用的数据修正入口，可删除所选待分班 / 已进班预留（不清理班级报名）
  def batch_destroy
    return head :not_found unless access.admin?

    back = admin_reservations_path(**index_params)
    ids = Array(params[:reservation_ids]).map(&:to_i).uniq.reject(&:zero?)
    reservations = visible_reservations.where(id: ids).includes(:student, :semester).to_a

    if reservations.empty?
      redirect_to back, alert: "请选择要删除的预留"
      return
    end

    unless ensure_preparable_reservations!(reservations, back: back)
      return
    end

    Reservation.transaction { reservations.each(&:destroy!) }
    redirect_to back, notice: "已删除 #{reservations.size} 条预留记录"
  end

  # 修改预留目标（年级 / 班型 / 教师）；已进班的预留不可改
  def update
    reservation = visible_reservations.find(params[:id])
    unless SemesterWritePolicy.preparable?(reservation.semester)
      return respond_to_update(reservation, alert: SemesterWritePolicy.message_for(reservation.semester, requirement: :preparation))
    end
    if reservation.generated?
      return respond_to_update(reservation, alert: "已进班的预留不能修改，请在对应班级中调整")
    end

    grade = Grade.find_by(id: params[:grade_id])
    genre = params[:genre]
    teacher = reservation.student.campuse.teachers.active.find_by(id: params[:teacher_id], subject_id: reservation.subject_id) if params[:teacher_id].present?

    # 班型不再要求操作人有该班型授权：跨班型预留（创新⇄提高）是常态，授权边界守在生成 / 分班环节
    if grade.blank? || !reservation.editable_grades.exists?(grade.id) || !SemesterKlass::GENRE_MAP.value?(genre) ||
       (grade_director? && !allowed_grade_ids.include?(grade.id))
      return respond_to_update(reservation, alert: "请选择目标年级和班型")
    end
    if params[:teacher_id].present? && teacher.blank?
      return respond_to_update(reservation, alert: "所选教师不是本科目的在任教师")
    end
    if teacher && !teacher.covers?(grade.id, genre)
      return respond_to_update(reservation, alert: "该教师没有该年级 / 班型的带课权限")
    end

    if params.key?(:paid) && !access.admin?
      return respond_to_update(reservation, alert: "只有管理员可以变更缴费状态")
    end

    attributes = { grade: grade, genre: genre, teacher: teacher }
    attributes[:paid] = ActiveModel::Type::Boolean.new.cast(params[:paid]) == true if params.key?(:paid)
    reservation.update!(attributes)
    respond_to_update(reservation, notice: "已更新 #{reservation.student.name} 的预留")
  rescue ActiveRecord::RecordInvalid => e
    respond_to_update(reservation, alert: "更新预留失败：#{e.record.errors.full_messages.join("；")}")
  end

  # 预留表行内切换缴费标记；未缴 ↔ 已缴，只有管理员可以变更
  def toggle_paid
    return head :not_found unless access.admin?

    reservation = visible_reservations.find(params[:id])
    unless SemesterWritePolicy.preparable?(reservation.semester)
      return respond_to_update(reservation, alert: SemesterWritePolicy.message_for(reservation.semester, requirement: :preparation))
    end
    new_paid = !reservation.paid?
    reservation.update!(paid: new_paid)
    state = new_paid ? "已缴费" : "未缴费"
    respond_to_update(reservation, notice: "#{reservation.student.name} 已标记为#{state}")
  end

  # 取消预留；已进班的预留不可取消
  def destroy
    reservation = visible_reservations.find(params[:id])
    unless SemesterWritePolicy.preparable?(reservation.semester)
      redirect_back_or_to admin_reservations_path,
        alert: SemesterWritePolicy.message_for(reservation.semester, requirement: :preparation)
      return
    end
    if reservation.generated?
      redirect_back_or_to admin_reservations_path, alert: "已进班的预留不能取消，请在对应班级中移出学员"
      return
    end

    reservation.destroy!
    redirect_back_or_to admin_reservations_path, notice: "已取消 #{reservation.student.name} 的预留"
  end

  private
    def respond_to_update(reservation, notice: nil, alert: nil)
      if notice
        redirect_back_or_to admin_reservations_path, notice: notice
      else
        redirect_back_or_to admin_reservations_path, alert: alert
      end
    end

    # 授权范围由 AdminAccess 统一维护；年级主任只看来源班属于自己的预留
    def visible_reservations
      access.visible_reservations
    end

    # 预留管理只允许操作当前学期或下学期（准备期）的预留；历史 / 更晚未来学期统一拒绝
    def ensure_preparable_reservations!(reservations, back:)
      blocked = Array(reservations).find { |reservation| !SemesterWritePolicy.preparable?(reservation.semester) }
      return true if blocked.nil?

      redirect_to back, alert: SemesterWritePolicy.message_for(blocked.semester, requirement: :preparation)
      false
    end

    def index_params
      { q: params[:q]&.to_unsafe_h, status: params[:status], view: params[:view] }.compact
    end

    # 粘贴的名单：每行一个姓名，从 Excel 复制多列时取第一列，也接受逗号 / 顿号 / 分号分隔；
    # 直接从列表复制的「张三（序号 2）」去掉序号后缀后再匹配。
    def batch_paid_names
      params[:names].to_s.split(/\r?\n/).flat_map do |line|
        line.split(/[\t,，、;；]/)
      end.map { |name| name.strip.sub(/（序号\s*\d+）\z/, "").presence }.compact.uniq
    end

    # 批量缴费的匹配范围与列表一致：可见预留 ∩ 目标下学期 ∩ 当前筛选（含状态卡）
    def batch_paid_scope
      scope = visible_reservations.merge(Reservation.ransack(params[:q]).result)
      semester = Current.semester&.related_next_semester
      scope = semester ? scope.where(semester_id: semester.id) : scope.none
      scope = scope.pending if params[:status] == "pending"
      scope = scope.generated if params[:status] == "generated"
      scope
    end

    def batch_paid_alert(missing:)
      flash[:details_token] = FlashDetails.store(missing.map { |name| "未匹配：#{name}" })
      "名单里的 #{missing.size} 个姓名在当前筛选范围里都没有匹配到预留"
    end

    # 超级管理员不受年级限制；管理员限授权年级；年级主任再限授权班型。
    def reservation_class_in_scope?(settings)
      return true if access.admin?
      return false unless allowed_grade_ids.include?(settings[:grade].id)
      return true unless access.grade_director?

      allowed_genre_codes.include?(settings[:genre])
    end

    # 按分组批量生成下学期班级，仅加入选中的预留学员；每个分组的班级信息（年级 / 班型 / 阶段 / 教师 / 课次）可单独调整
    def batch_generate_klasses(reservations, back)
      return unless ensure_preparable_reservations!(reservations, back: back)

      plans = reservations.group_by(&:group_key).map do |_key, group|
        sample = group.first
        [ sample, klass_settings_for(sample), group ]
      end

      if plans.any? { |_sample, settings, _group| settings[:teacher].blank? }
        redirect_to back, alert: "部分分组未选择本科目的在任教师，无法生成班级"
        return
      end

      if plans.any? { |_sample, settings, _group| !reservation_class_in_scope?(settings) }
        redirect_to back,
          alert: access.grade_director? ? "年级主任只能在授权年级与班型内生成班级" : "只能在授权年级内生成班级"
        return
      end

      klasses = []
      enrolled_total = 0
      grade_skipped_total = 0
      same_subject_names = []
      conflict_labels = []
      failed_total = 0
      ActiveRecord::Base.transaction do
        plans.each do |sample, settings, group|
          # 该分组无人升级到目标年级时整组跳过，不生成空班
          if group.none? { |reservation| reservation.student.grade_id == settings[:grade].id }
            grade_skipped_total += group.size
            next
          end

          klass = create_klass_for(
            semester: sample.semester, grade: settings[:grade], subject: sample.subject,
            genre: settings[:genre], phase: settings[:phase], teacher: settings[:teacher],
            times: settings[:times]
          )
          enrolled, grade_skipped, subject_conflicts, enrollment_conflicts, failed = enroll(klass, group)
          enrolled_total += enrolled
          grade_skipped_total += grade_skipped
          same_subject_names.concat(subject_conflicts)
          conflict_labels.concat(enrollment_conflicts)
          failed_total += failed
          klasses << klass
        end
      end

      if klasses.empty?
        redirect_to back, alert: "所选学员尚未升级到目标年级（本学年升年级请在「升年级」页预览并确认执行），请先将学员升到目标年级后再生成班级"
        return
      end

      ahoy.track "预留生成班级", klass_count: klasses.size, enrolled_count: enrolled_total,
        semester_id: klasses.first.semester_id, channel: analytics_channel

      message = "已生成 #{klasses.size} 个班级，加入 #{enrolled_total} 名预留学员"
      message += "（另有 #{grade_skipped_total} 名未升级，已跳过，升级后可再次生成）" if grade_skipped_total.positive?
      message += "（另有 #{conflict_labels.size} 人因时段冲突已一并加入，请后续手动调整：#{conflict_labels.join("、")}）" if conflict_labels.any?
      message += "（另有 #{same_subject_names.join("、")} 已在同学期同科目其他班，已一并加入，请确认）" if same_subject_names.any?
      message += "（另有 #{failed_total} 名未能加入，请检查班级课次）" if failed_total.positive?
      redirect_to back, flash: conflict_labels.any? ? { warning: message } : { notice: message }
    rescue ActiveRecord::RecordInvalid => e
      redirect_to back, alert: "生成班级失败：#{e.record.errors.full_messages.join("；")}"
    end

    # 读取弹窗里该分组自定义的班级信息，缺省时回退到预留本身的取值
    def klass_settings_for(sample)
      settings = params.dig(:groups, sample.group_key_string) || {}
      SemesterScheduling::PlacementService.klass_settings_for(
        sample, settings: settings, campuse: Current.campuse
      )
    end

    # 把选中的预留学员加入一个已有班级（须同一目标学期、科目与年级）
    def batch_join_existing(reservations, back)
      return unless ensure_preparable_reservations!(reservations, back: back)

      klass = visible_klasses(Current.campuse.semester_klasses)
        .includes(:semester, :subject)
        .find_by(id: params[:klass_id])

      if klass && !SemesterWritePolicy.preparable?(klass.semester)
        redirect_to back, alert: SemesterWritePolicy.message_for(klass.semester, requirement: :preparation)
        return
      end

      unless klass && reservations.all? { |reservation| same_target?(reservation, klass) }
        redirect_to back, alert: "所选学员须属于同一目标学期、科目与年级，且与所选班级一致"
        return
      end

      enrolled = 0
      grade_skipped = 0
      subject_conflicts = []
      conflict_labels = []
      failed = 0
      ActiveRecord::Base.transaction { enrolled, grade_skipped, subject_conflicts, conflict_labels, failed = enroll(klass, reservations) }

      ahoy.track "预留加入班级", enrolled_count: enrolled, klass_id: klass.id, channel: analytics_channel

      message = "已将 #{enrolled} 名学员加入班级 #{klass.name}"
      message += "（另有 #{grade_skipped} 名年级与班级不符，已跳过）" if grade_skipped.positive?
      message += "（另有 #{conflict_labels.size} 人因时段冲突已一并加入，请后续手动调整：#{conflict_labels.join("、")}）" if conflict_labels.any?
      message += "（另有 #{subject_conflicts.join("、")} 已在同学期同科目其他班，已一并加入，请确认）" if subject_conflicts.any?
      message += "（另有 #{failed} 名未能加入，请检查班级课次）" if failed.positive?
      redirect_to back, flash: conflict_labels.any? ? { warning: message } : { notice: message }
    rescue ActiveRecord::RecordInvalid => e
      redirect_to back, alert: "加入班级失败：#{e.record.errors.full_messages.join("；")}"
    end

    def same_target?(reservation, klass)
      reservation.semester_id == klass.semester_id &&
        reservation.subject_id == klass.subject_id &&
        reservation.grade_id == klass.grade_id
    end

    def create_klass_for(semester:, grade:, subject:, genre:, phase:, teacher:, times: nil)
      SemesterScheduling::PlacementService.create_klass_for(
        campuse: Current.campuse, user: Current.user, semester: semester, grade: grade,
        subject: subject, genre: genre, phase: phase, teacher: teacher, times: times
      )
    end

    # 学员年级与班级年级一致才可进班：只加入已升级到目标年级的预留学员，
    # 未升级的跳过（预留保持待分班，升级后可再次生成 / 进班）；同学期已在同科目其他班的仍加入，只做提醒；
    # 与同学期其他班时段冲突的也一并加入，返回冲突名单供黄色警告提示，请后续手动调整。
    # 返回 [已加入, 年级不符跳过, 同科目重复加入数, 时段冲突已加入, 未能加入数]
    def enroll(klass, reservations)
      SemesterScheduling::PlacementService.enroll(klass, reservations)
    end

    def batch_group_label(reservation)
      "#{reservation.grade.name} · #{reservation.subject.name} · " \
        "#{SemesterKlass::GENRE_MAP_REVERSE[reservation.genre]} #{SemesterKlass::PHASE_PREFIX[reservation.phase]}"
    end

    # 班级页跳转带来的源班级筛选 id
    def reservation_source_klass_id
      q = params[:q]
      q = q.to_unsafe_h if q.respond_to?(:to_unsafe_h)
      q.is_a?(Hash) ? q["source_semester_klass_id_eq"].presence : nil
    end

    # 筛选栏复选按钮组的选中值（q[grade_id_in][] 等）
    def selected_filter_values(key)
      q = params[:q]
      q = q.to_unsafe_h if q.respond_to?(:to_unsafe_h)
      return [] unless q.is_a?(Hash)

      Array(q[key.to_s]).map(&:to_s)
    end

    # 当前页按「待分班分组 / 已进班班级」聚合，视图据此渲染分组表头
    def reservation_sections(reservations)
      pending = reservations.reject(&:generated?)
        .sort_by do |reservation|
          [ reservation.semester_id, reservation.grade_id, reservation.subject_id, reservation.genre.to_s,
            reservation.teacher_id.to_i, reservation.phase, reservation.student.name.to_s, reservation.id ]
        end
      generated = reservations.select(&:generated?)
        .sort_by { |reservation| [ reservation.semester_klass&.name.to_s, reservation.student.name.to_s, reservation.id ] }

      pending.group_by(&:group_key).map do |_key, records|
        {
          kind: :pending,
          label: batch_group_label(records.first),
          group_key: records.first.group_key_string,
          records: records
        }
      end + generated.group_by(&:semester_klass_id).map do |klass_id, records|
        klass = records.first.semester_klass
        {
          kind: :generated,
          label: klass&.name.to_s,
          klass: klass,
          group_key: "generated-#{klass_id}",
          records: records
        }
      end
    end

    # 已进班预留的报名记录（含已移出），按 [班级, 学员] 索引
    def generated_enrollments(sections)
      generated = sections.select { |section| section[:kind] == :generated }.flat_map { |section| section[:records] }
      return {} if generated.empty?

      KlassStudent
        .where(student_id: generated.map(&:student_id), semester_klass_id: generated.map(&:semester_klass_id))
        .index_by { |enrollment| [ enrollment.semester_klass_id, enrollment.student_id ] }
    end

    def configured_times(semester, grade, subject)
      SemesterScheduling::PlacementService.configured_times(
        semester, grade, subject, campuse: Current.campuse
      )
    end
end
