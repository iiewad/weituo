class AddSourceCourseToMakeupAttendances < ActiveRecord::Migration[8.1]
  def up
    add_reference :makeup_attendances, :source_course, foreign_key: { to_table: :courses, on_delete: :cascade }
    add_index :makeup_attendances, %i[source_semester_klass_id source_course_id]

    # 旧记录按原班同序号课次回填，供源班考勤格展示「外补」标记
    execute <<~SQL.squish
      UPDATE makeup_attendances
      JOIN courses AS makeup_courses ON makeup_courses.id = makeup_attendances.course_id
      JOIN courses AS source_courses
        ON source_courses.semester_klass_id = makeup_attendances.source_semester_klass_id
       AND source_courses.seq = makeup_courses.seq
      SET makeup_attendances.source_course_id = source_courses.id
    SQL
  end

  def down
    remove_reference :makeup_attendances, :source_course
  end
end
