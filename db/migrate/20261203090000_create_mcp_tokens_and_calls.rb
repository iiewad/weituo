class CreateMcpTokensAndCalls < ActiveRecord::Migration[8.1]
  def change
    create_table :mcp_tokens do |t|
      t.references :user, null: false, foreign_key: true
      t.references :campuse, null: false, foreign_key: true
      t.string :name, null: false
      t.string :token_digest, null: false
      t.string :token_prefix, null: false
      t.datetime :last_used_at
      t.datetime :expires_at
      t.datetime :revoked_at
      t.timestamps
    end
    add_index :mcp_tokens, :token_digest, unique: true
    add_index :mcp_tokens, [ :user_id, :campuse_id ]

    create_table :mcp_calls do |t|
      t.references :mcp_token, null: true, foreign_key: true
      t.string :tool, null: false
      t.string :status, null: false
      t.integer :duration_ms
      t.text :error_message
      t.datetime :created_at, null: false
    end
    add_index :mcp_calls, :created_at
  end
end
