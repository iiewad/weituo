# 班级归属：owner 使用 semester_klasses.grade_director_id，
# 年级主任与管理员（都按年级 + 班型授权）都可以成为归属人；
# created_by_id 仅保留创建人审计；归属变更会写入 GradeDirectorAuditLog。
class GradeDirectorClassOwnership
  class << self
    # 当前 (校区, 年级, 班型) 唯一有效归属人；无有效授权时返回 nil。
    def owner_for(campuse_id, grade_id, genre)
      UserCampuse.student_managers.where(campuse_id:)
        .joins(:user).where(users: { archived_at: nil })
        .includes(:user).find do |grant|
          Array(grant.grade_ids).map(&:to_i).include?(grade_id.to_i) &&
            Array(grant.genre_ids).include?(genre.to_s)
        end&.user
    end

    def valid_owner?(user, campuse_id, grade_id, genre)
      user.present? && owner_for(campuse_id, grade_id, genre) == user
    end

    # 授权新增/变更或手动同步：把授权校区当前学期匹配的班级归到该归属人。
    # 已有其他归属人的班级不抢占；NULL 或已属于本人的班级会被设置。
    def assign_current_semester!(user, school: nil, actor: nil)
      return 0 if user.archived?

      grants = UserCampuse.student_managers.where(user_id: user.id)
      grants = grants.where(school_id: school.id) if school
      grants.sum do |grant|
        semester = Semester.effective_current(grant.campuse_id)
        grade_ids = Array(grant.grade_ids).map(&:to_i)
        genre_ids = Array(grant.genre_ids).map(&:to_s)
        next 0 if semester.nil? || grade_ids.empty? || genre_ids.empty?

        scope = SemesterKlass.where(
          campuse_id: grant.campuse_id,
          semester_id: semester.id,
          grade_id: grade_ids,
          genre: genre_ids
        )
        assigned_ids = scope.where(grade_director_id: nil).pluck(:id)
        updated = scope.where(grade_director_id: [ nil, user.id ])
          .update_all(grade_director_id: user.id, updated_at: Time.current)
        GradeDirectorAuditLog.record_classes!(
          event: "class_assigned", user:, klass_ids: assigned_ids, actor:
        ) if assigned_ids.any?
        updated
      end
    end

    # 授权移除/收窄/存档：清除已移除 (校区, 年级, 班型) 范围内属于该归属人的归属。
    # 执行时重新核对当前授权，避免授权刚被重新加回时误清。
    def clear!(user, removed_pairs, actor: nil)
      covered = UserCampuse.class_owner_pairs(user.id, active_users_only: true)
      removed_pairs.sum do |pair|
        campuse_id = pair["campuse_id"].to_i
        grade_id = pair["grade_id"].to_i
        genre = pair["genre"].to_s
        next 0 if covered.include?([ campuse_id, grade_id, genre ])

        scope = SemesterKlass.where(campuse_id:, grade_id:, genre:, grade_director_id: user.id)
        scope = scope.where.not(semester_id: historical_semester_ids(campuse_id))
        cleared_ids = scope.pluck(:id)
        count = scope.update_all(grade_director_id: nil, updated_at: Time.current)
        if cleared_ids.any?
          GradeDirectorAuditLog.record_classes!(
            event: "class_released", user:, klass_ids: cleared_ids, actor:
          )
        end
        count
      end
    end

    # 从旧的 created_by 归属回填当前 active 年级主任；created_by 不在对应授权时保持 NULL。
    def backfill!(dry_run: false)
      count = 0
      assigned = Hash.new { |hash, owner| hash[owner] = [] }
      SemesterKlass.where(grade_director_id: nil).where.not(created_by_id: nil).find_each do |klass|
        next if SemesterWritePolicy.historical?(klass.semester)

        owner = owner_for(klass.campuse_id, klass.grade_id, klass.genre)
        next unless owner && owner.id == klass.created_by_id

        count += 1
        next if dry_run

        klass.update_columns(grade_director_id: owner.id, updated_at: Time.current)
        assigned[owner] << klass.id
      end
      assigned.each do |owner, klass_ids|
        GradeDirectorAuditLog.record_classes!(event: "class_assigned", user: owner, klass_ids:)
      end
      count
    end

    private
      def historical_semester_ids(campuse_id)
        current = Semester.effective_current(campuse_id)
        return [] if current.nil?

        Semester.where(campuse_id: campuse_id).where(seq: ...current.seq).select(:id)
      end
  end
end
