class AddCalendarTypeToSemesters < ActiveRecord::Migration[8.1]
  def up
    add_column :semesters, :calendar_type, :string, null: false, default: "weekend"
    # 名称是现存数据里唯一能区分春秋/暑寒的线索：寒、暑学期按天连排
    execute "UPDATE semesters SET calendar_type = 'daily' WHERE name LIKE '%寒%' OR name LIKE '%暑%'"
  end

  def down
    remove_column :semesters, :calendar_type
  end
end
