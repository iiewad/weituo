class AddStudentsListQueryIndexes < ActiveRecord::Migration[8.1]
  def change
    add_index :students, %i[campuse_id grade_id deleted_at]
    add_index :klass_students, %i[student_id status archived_at]
    add_index :attendances, %i[klass_student_id status]
  end
end
