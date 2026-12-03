# MCP 访问令牌：一个令牌绑定一个账号 + 一个校区，明文只在创建时返回一次。
class McpToken < ApplicationRecord
  TOKEN_PREFIX = "wtmcp_".freeze
  PREFIX_LENGTH = 12

  belongs_to :user
  belongs_to :campuse
  has_many :mcp_calls, dependent: :nullify

  validates :name, presence: true, length: { maximum: 60 }
  validates :token_digest, presence: true, uniqueness: true
  validates :token_prefix, presence: true

  scope :active, -> { where(revoked_at: nil).where("expires_at IS NULL OR expires_at > ?", Time.current) }

  # 返回 [记录, 明文令牌]；明文不落库。
  def self.issue!(user:, campuse:, name:, expires_at: nil)
    raw = "#{TOKEN_PREFIX}#{SecureRandom.urlsafe_base64(32)}"
    token = create!(
      user:, campuse:, name: name.to_s.strip, expires_at:,
      token_digest: digest(raw), token_prefix: raw.first(PREFIX_LENGTH)
    )
    [ token, raw ]
  end

  def self.authenticate(raw)
    return nil if raw.blank?

    token = find_by(token_digest: digest(raw))
    token if token&.usable?
  end

  def self.digest(raw)
    Digest::SHA256.hexdigest(raw.to_s)
  end

  def usable?
    return false if revoked_at || user.archived?
    return false if expires_at && expires_at.past?

    user.user_campuses.where(campuse_id:).where(role: UserCampuse::ROLES.keys.map(&:to_s)).exists?
  end

  def revoke!
    update!(revoked_at: Time.current)
  end

  # 每次调用都写库成本偏高，最多每分钟刷新一次使用时间。
  def touch_last_used!
    return if last_used_at && last_used_at > 1.minute.ago

    update_column(:last_used_at, Time.current)
  end

  def masked_token
    "#{token_prefix}…"
  end
end
