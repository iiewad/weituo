class CreateGradeDirectorScopes < ActiveRecord::Migration[8.1]
  def up
    create_table :grade_director_scopes do |t|
      t.references :user_campuse, null: false, foreign_key: { on_delete: :cascade }
      t.references :campuse, null: false, foreign_key: true
      t.references :grade, null: false, foreign_key: true
      t.string :genre, null: false

      t.timestamps
    end

    backfill_scopes

    add_index :grade_director_scopes, [ :campuse_id, :grade_id, :genre ], unique: true,
      name: "index_grade_director_scopes_on_slot"
  end

  def down
    drop_table :grade_director_scopes
  end

  private
    # 从现有 user_campuses 的 JSON 授权展开「校区 + 年级 + 班型」唯一槽位。
    # 历史上若存在重复槽位（旧数据或绕过校验），保留最早的一条并输出提示，避免建唯一索引失败。
    def backfill_scopes
      user_campuse_class = Class.new(ActiveRecord::Base) { self.table_name = "user_campuses" }
      grade_class = Class.new(ActiveRecord::Base) { self.table_name = "grades" }
      scope_class = Class.new(ActiveRecord::Base) { self.table_name = "grade_director_scopes" }

      taken = {}
      user_campuse_class.where(role: "grade_director").find_each do |grant|
        valid_grade_ids = grade_class.where(campuse_id: grant.campuse_id).pluck(:id)
        Array(grant.grade_ids).map(&:to_i).each do |grade_id|
          next unless valid_grade_ids.include?(grade_id)

          Array(grant.genre_ids).map(&:to_s).each do |genre|
            slot = [ grant.campuse_id, grade_id, genre ]
            if taken.key?(slot)
              say "跳过重复年级主任槽位 #{slot.inspect}（授权 #{taken[slot]} 与 #{grant.id}）"
              next
            end

            taken[slot] = grant.id
            scope_class.insert_all!([ {
              user_campuse_id: grant.id,
              campuse_id: grant.campuse_id,
              grade_id:,
              genre:,
              created_at: Time.current,
              updated_at: Time.current
            } ])
          end
        end
      end
    end
end
