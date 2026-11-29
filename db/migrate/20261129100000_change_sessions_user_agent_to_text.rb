class ChangeSessionsUserAgentToText < ActiveRecord::Migration[8.1]
  def change
    change_column :sessions, :user_agent, :text
  end
end
