module McpApi
  # 一次 MCP 调用的权限与范围：令牌 → 账号 → 校区授权 → 年级范围 + 统计学期。
  # 校区永远来自令牌，不接受客户端参数。
  class Context
    attr_reader :token, :user, :campuse, :access, :semester, :base_url

    def initialize(token, semester_id: nil, base_url: nil)
      @token = token
      @user = token.user
      @campuse = token.campuse
      @access = AdminAccess.new(user: @user, campuse: @campuse)
      @base_url = base_url.presence
      @semester = resolve_semester(semester_id)
    end

    def role
      access.role
    end

    def grade_director?
      access.grade_director?
    end

    def can?(capability)
      access.can?(capability)
    end

    def allowed_grade_ids
      access.allowed_grade_ids
    end

    def require_capability!(capability, message:)
      raise Error.new(message, code: "forbidden") unless can?(capability)
    end

    # 统计总表 / 分类 / 趋势只对管理员与主管开放，年级主任只有班级预留。
    def require_overview!
      require_capability!(:view_reports, message: "无权限查看统计报表")
      raise Error.new("年级主任暂不支持统计总表", code: "forbidden") if grade_director?
    end

    def require_semester!
      raise Error.new("当前校区还没有学期，请联系管理员先创建学期", code: "no_semester") unless semester

      semester
    end

    def effective_grade_ids(requested, warnings: [])
      selected = Array(requested).filter_map { |id| Integer(id, exception: false) }.uniq
      return allowed_grade_ids if selected.empty?

      narrowed = selected & allowed_grade_ids
      warnings << "部分年级不在账号授权范围内，已自动忽略" if narrowed.size != selected.size
      narrowed
    end

    def grade_in_scope!(grade_id)
      grade = campuse.grades.find_by(id: grade_id)
      raise Error.new("年级不存在或不属于当前校区") unless grade
      raise Error.new("无权查看该年级", code: "forbidden") unless allowed_grade_ids.include?(grade.id)

      grade
    end

    def subject_in_scope!(subject_id)
      campuse.subjects.find_by(id: subject_id) ||
        raise(Error.new("科目不存在或不属于当前校区"))
    end

    def semester_hash(value = semester)
      value && { id: value.id, name: value.name, seq: value.seq }
    end

    def excluded_student_count(value = semester)
      return 0 unless value

      StudentExclusion.approved
        .where(campuse_id: campuse.id, semester_id: value.id)
        .where(student_id: access.editable_students(Student).select(:id))
        .count
    end

    private
      def resolve_semester(raw)
        value = raw.to_s.strip
        return default_semester if value.blank? || value == "current"

        campuse.semesters.find_by(id: value) ||
          raise(Error.new("学期不存在或不属于当前校区"))
      end

      def default_semester
        Semester.current(campuse.id) || campuse.semesters.order(:seq).last
      end
  end
end
