class ApplicationController < ActionController::Base
  include Authentication
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :set_sentry_user, if: :authenticated?
  before_action :authenticate_ahoy_user, if: :authenticated?

  helper_method :bootstrap_mode?

  private
    # Sentry 只记录账号 id（姓名、ip 等由 SentryScrubber 去掉），方便按账号定位问题
    def set_sentry_user
      Sentry.set_user(id: Current.user&.id) if defined?(Sentry)
    end

    # ahoy 的 visit 追踪先于会话恢复运行，这里把当前账号回填到 visit，
    # 并让后续 ahoy.track 的事件自动带上 user_id。
    def authenticate_ahoy_user
      ahoy.authenticate(Current.user)
    end

    # 系统尚无任何校区（初始部署或校区刚被全部删除）时为引导模式：
    # 允许已登录用户进入「学校管理」创建校区，否则将永远无法恢复配置
    def bootstrap_mode?
      authenticated? && Current.campuse.nil? && !Campuse.exists?
    end
end
