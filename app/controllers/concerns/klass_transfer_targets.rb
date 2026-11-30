# 转班目标班范围：同校区、同学期、同年级的其它班级，并受当前用户可见班级限制。
# 单学员转出与勾选批量转出共用，避免两处规则漂移。
module KlassTransferTargets
  extend ActiveSupport::Concern

  private
    def transfer_target_klasses_for(klass)
      visible_klasses(SemesterKlass.where(
        campuse_id: klass.campuse_id,
        semester_id: klass.semester_id,
        grade_id: klass.grade_id
      )).where.not(id: klass.id)
    end
end
