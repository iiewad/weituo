class FixGradeDirectorForeignKeyCascades < ActiveRecord::Migration[8.1]
  def up
    # 校区/年级被删除时，对应的审计日志与槽位记录应随之清理，否则 RESTRICT 外键会让删除操作失败。
    replace_foreign_key :grade_director_audit_logs, :campuses, on_delete: :cascade
    replace_foreign_key :grade_director_scopes, :campuses, on_delete: :cascade
    replace_foreign_key :grade_director_scopes, :grades, on_delete: :cascade
  end

  def down
    replace_foreign_key :grade_director_audit_logs, :campuses
    replace_foreign_key :grade_director_scopes, :campuses
    replace_foreign_key :grade_director_scopes, :grades
  end

  private
    def replace_foreign_key(from_table, to_table, **options)
      remove_foreign_key from_table, to_table
      add_foreign_key from_table, to_table, **options
    end
end
