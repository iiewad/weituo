# 学员列表共用的筛选逻辑：管理人归属、沟通评价、最近沟通与联系状态，
# 在班学员管理与未入班学员跟进两个列表按沟通类型（家校沟通 / 销售沟通）共用。
module StudentListFilters
  extend ActiveSupport::Concern

  CONTACT_STATUS_FILTERS = %w[uncontacted contacted].freeze

  private
    def selected_grade_ids
      q = params[:q]
      raw = q.respond_to?(:to_unsafe_h) ? q[:grade_id_in] : nil
      Array(raw).map(&:to_s)
    end

    def normalized_q_params
      q = params[:q]
      q = q.to_unsafe_h if q.respond_to?(:to_unsafe_h)
      q.blank? ? nil : q
    end

    # 「管理人」筛选只影响展示，不改变授权年级内的可编辑范围。
    # 年级主任只有两种范围：年级全部（不按管理人过滤）/ 只看我管理的（mine）。
    # admin/manager 可多选，取值：mine / unassigned（未分配管理人）/ 管理人 id。
    def normalize_manager_filter(values)
      allowed = grade_director? ? %w[mine] : %w[mine unassigned]
      Array(values).map(&:to_s).select do |value|
        allowed.include?(value) ||
          (!grade_director? && value.match?(/\A\d+\z/) && student_manager_grants.any? { |grant| grant.user_id == value.to_i })
      end
    end

    def manager_filter_options
      # 年级主任只有一个「只看我管理的」开关，在视图里单独渲染，不走选项列表。
      return [] if grade_director?

      options = [ [ "未分配管理人", "unassigned" ] ]
      options.unshift([ "我为管理人", "mine" ]) if access.manager?
      managers = student_manager_grants.map(&:user).uniq
      managers = managers.reject { |user| user == Current.user } if access.manager?
      options + managers.sort_by(&:name).map { |user| [ user.name, user.id.to_s ] }
    end

    def student_manager_grants
      @student_manager_grants ||= UserCampuse.student_managers
        .where(campuse_id: Current.campuse.id)
        .joins(:user).where(users: { archived_at: nil })
        .includes(:user)
        .to_a
    end

    def apply_manager_filter(scope)
      ids = scope.pluck(:id)
      @manager_assignments = GradeDirectorAssignment.for_students(
        ids, campuse: Current.campuse, semester: Current.semester
      )

      matched_ids = @manager_filter.flat_map do |filter|
        case filter
        when "mine"
          @manager_assignments.select { |_student_id, director| director == Current.user }.keys
        when "unassigned"
          ids - @manager_assignments.keys
        else
          @manager_assignments.select { |_student_id, director| director.id == filter.to_i }.keys
        end
      end

      scope.where(id: matched_ids.uniq)
    end

    # 最近一条沟通筛选：按沟通类型隔离，sales 看意向（intention），家校看评分（score）；
    # 每个学员只取最新一条记录，0（不需要预警）与空（进行中）都不计入。
    def latest_communication_student_ids(value, note_type: CommunicationNote::DEFAULT_NOTE_TYPE)
      column = note_type == "sales" ? :intention : :score
      latest_values = CommunicationNote.where(campuse_id: Current.campuse.id, note_type: note_type).recent
        .pluck(:student_id, column)
        .each_with_object({}) { |(student_id, latest_value), latest| latest[student_id] = latest_value unless latest.key?(student_id) }
      latest_values.select { |_student_id, latest_value| latest_value == value }.keys
    end

    # 只接受 0-5 档，其余值（含空值、非法字符串）都按「全部」处理。
    def normalize_communication_score(value)
      return nil if value.blank?

      score = Integer(value.to_s, exception: false)
      score && CommunicationNote::SCORES.key?(score) ? score : nil
    end

    # 只接受销售意向档位，其余值（含空值、非法字符串）都按「全部」处理。
    def normalize_sales_intention(value)
      value = value.to_s
      CommunicationNote::SALES_INTENTIONS.key?(value) ? value : nil
    end

    def latest_communication_scores(student_ids)
      CommunicationNote.home_school.where(campuse_id: Current.campuse.id, student_id: student_ids).recent
        .pluck(:student_id, :score)
        .each_with_object({}) { |(student_id, score), scores| scores[student_id] = score unless scores.key?(student_id) }
    end

    # 一次查询取每个学员最近一条指定类型的沟通，供未入班跟进列表展示。
    def latest_communication_notes(student_ids, note_type:)
      CommunicationNote.where(campuse_id: Current.campuse.id, student_id: student_ids, note_type: note_type).recent
        .pluck(:student_id, :happened_at, :score, :intention, :channel)
        .each_with_object({}) do |(student_id, happened_at, score, intention, channel), latest|
          latest[student_id] ||= { happened_at: happened_at, score: score, intention: intention, channel: channel }
        end
    end

    # 联系状态只看当前校区指定类型是否有沟通记录（跨学期），不区分评价。
    def normalize_contact_status(value)
      value = value.to_s
      CONTACT_STATUS_FILTERS.include?(value) ? value : nil
    end

    def contacted_student_ids_subquery(note_type:)
      CommunicationNote.where(campuse_id: Current.campuse.id, note_type: note_type).select(:student_id).distinct
    end

    def apply_contact_status_filter(scope, status, note_type:)
      case status
      when "contacted"
        scope.where(id: contacted_student_ids_subquery(note_type: note_type))
      when "uncontacted"
        scope.where.not(id: contacted_student_ids_subquery(note_type: note_type))
      else
        scope
      end
    end

    # 未入班跟进页筛选参数（删除后回跳保留状态卡与筛选）。
    def follow_up_list_params
      {
        contact_status: normalize_contact_status(params[:contact_status]),
        manager: normalize_manager_filter(params[:manager]).presence,
        duplicate: ("1" if params[:duplicate] == "1"),
        intention: normalize_sales_intention(params[:intention]),
        q: normalized_q_params
      }.compact
    end
end
