class SplitCommunicationNoteSummaryAndAddScore < ActiveRecord::Migration[8.1]
  def up
    add_column :communication_notes, :student_issue, :text
    add_column :communication_notes, :parent_feedback, :text
    add_column :communication_notes, :school_plan, :text
    add_column :communication_notes, :score, :integer

    # 旧记录的沟通要点整体迁到「学生存在的问题」，另外两段留空；评分保持未评分。
    execute <<~SQL.squish
      UPDATE communication_notes
      SET student_issue = summary,
          parent_feedback = '',
          school_plan = ''
    SQL

    change_column_null :communication_notes, :student_issue, false
    change_column_null :communication_notes, :parent_feedback, false, ""
    change_column_null :communication_notes, :school_plan, false, ""

    remove_column :communication_notes, :summary
  end

  def down
    add_column :communication_notes, :summary, :text

    execute "UPDATE communication_notes SET summary = student_issue"

    change_column_null :communication_notes, :summary, false

    remove_column :communication_notes, :student_issue
    remove_column :communication_notes, :parent_feedback
    remove_column :communication_notes, :school_plan
    remove_column :communication_notes, :score
  end
end
