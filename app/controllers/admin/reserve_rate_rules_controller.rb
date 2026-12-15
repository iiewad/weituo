class Admin::ReserveRateRulesController < AdminController
  before_action -> { require_capability!(:manage_reserve_setting, message: "无权限维护预留率阈值规则") }
  before_action :resolve_semester
  before_action :set_rule, only: [ :update, :destroy ]

  def index
    @rules = scope_rules.includes(:grade, :subject).order(:grade_id, :subject_id, :genre, :id)
    @grades = Current.campuse.grades.order(:level)
    @subjects = Current.campuse.subjects.ordered
    @genres = SemesterKlass::GENRE_MAP
    @default_threshold = Current.campuse.reserve_rate_threshold
    @editing = params[:edit_id].presence
  end

  def create
    rule = scope_rules.new(rule_params)
    if rule.save
      redirect_to admin_reserve_rate_rules_path(semester_id: @semester.id), notice: "阈值规则已添加"
    else
      redirect_to admin_reserve_rate_rules_path(semester_id: @semester.id),
        alert: "阈值规则添加失败：#{rule.errors.full_messages.join("；")}"
    end
  end

  def update
    if @rule.update(rule_params)
      redirect_to admin_reserve_rate_rules_path(semester_id: @semester.id), notice: "阈值规则已更新"
    else
      redirect_to admin_reserve_rate_rules_path(semester_id: @semester.id, edit_id: @rule.id),
        alert: "阈值规则更新失败：#{@rule.errors.full_messages.join("；")}"
    end
  end

  def destroy
    @rule.destroy
    redirect_to admin_reserve_rate_rules_path(semester_id: @semester.id), notice: "阈值规则已删除"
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

    def scope_rules
      ReserveRateRule.where(campuse_id: Current.campuse.id, semester_id: @semester.id)
    end

    def set_rule
      @rule = scope_rules.find(params[:id])
    end

    def rule_params
      raw = params.require(:reserve_rate_rule).permit(:grade_id, :subject_id, :genre, :threshold)
      # 下拉留空 = 通配维度，空串归一为 nil
      raw.to_h.transform_values { |value| value.presence }
    end
end
