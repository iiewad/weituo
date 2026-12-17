class SplitDailyCalendarEntriesByPhase < ActiveRecord::Migration[8.1]
  def up
    execute(<<~SQL)
      INSERT INTO semester_calendar_entries (semester_id, seq, day_type, date, note, created_at, updated_at)
      SELECT e.semester_id, e.seq, p.day_type, e.date, e.note, NOW(), NOW()
      FROM semester_calendar_entries e
      JOIN semesters s ON s.id = e.semester_id AND s.calendar_type = 'daily'
      JOIN (SELECT 'phase1' AS day_type UNION ALL SELECT 'phase2' AS day_type) p
      WHERE e.day_type = 'all'
    SQL
    execute(<<~SQL)
      DELETE e FROM semester_calendar_entries e
      JOIN semesters s ON s.id = e.semester_id AND s.calendar_type = 'daily'
      WHERE e.day_type = 'all'
    SQL
  end

  def down
    execute(<<~SQL)
      INSERT INTO semester_calendar_entries (semester_id, seq, day_type, date, note, created_at, updated_at)
      SELECT e.semester_id, e.seq, 'all', e.date, e.note, NOW(), NOW()
      FROM semester_calendar_entries e
      JOIN semesters s ON s.id = e.semester_id AND s.calendar_type = 'daily'
      WHERE e.day_type = 'phase1'
    SQL
    execute(<<~SQL)
      DELETE e FROM semester_calendar_entries e
      JOIN semesters s ON s.id = e.semester_id AND s.calendar_type = 'daily'
      WHERE e.day_type IN ('phase1', 'phase2')
    SQL
  end
end
