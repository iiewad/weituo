class AddDayTypeToSemesterKlasses < ActiveRecord::Migration[8.1]
  def up
    add_column :semester_klasses, :day_type, :string
    # 仅周末学期回填：按已开课课次的周六(7)/周日(1)多数票推断，平票或全为工作日留空
    execute <<~SQL
      UPDATE semester_klasses sk
      JOIN semesters s ON s.id = sk.semester_id AND s.calendar_type = 'weekend'
      JOIN (
        SELECT c.semester_klass_id,
               SUM(DAYOFWEEK(c.start_date) = 7) AS sat_count,
               SUM(DAYOFWEEK(c.start_date) = 1) AS sun_count
          FROM courses c
         WHERE c.start_date IS NOT NULL
         GROUP BY c.semester_klass_id
      ) t ON t.semester_klass_id = sk.id
      SET sk.day_type = CASE
        WHEN t.sat_count > t.sun_count THEN 'saturday'
        WHEN t.sun_count > t.sat_count THEN 'sunday'
      END
    SQL
  end

  def down
    remove_column :semester_klasses, :day_type
  end
end
