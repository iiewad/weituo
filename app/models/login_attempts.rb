class LoginAttempts
  THRESHOLD = 3
  WINDOW = 30.minutes
  PREFIX = "login_attempts/"

  class << self
    def require_captcha?(ip:, name: nil)
      return true if count(:ip, ip) >= THRESHOLD

      normalized = normalize_name(name)
      normalized.present? && count(:name, normalized) >= THRESHOLD
    end

    def failure_count(ip:, name: nil)
      normalized = normalize_name(name)
      counts = [ count(:ip, ip) ]
      counts << count(:name, normalized) if normalized.present?
      counts.max
    end

    def record_failure(ip:, name: nil)
      Rails.cache.increment(key_for(:ip, ip), 1, expires_in: WINDOW)
      normalized = normalize_name(name)
      Rails.cache.increment(key_for(:name, normalized), 1, expires_in: WINDOW) if normalized.present?
    end

    def clear(ip:, name: nil)
      Rails.cache.delete(key_for(:ip, ip))
      normalized = normalize_name(name)
      Rails.cache.delete(key_for(:name, normalized)) if normalized.present?
    end

    def normalize_name(name)
      ActiveSupport::Inflector.transliterate(name.to_s.scrub.unicode_normalize(:nfkc).strip.downcase)
    end

    private
      def count(kind, value)
        Rails.cache.read(key_for(kind, value)).to_i
      end

      def key_for(kind, value)
        digest = OpenSSL::HMAC.hexdigest("SHA256", Rails.application.secret_key_base, "#{kind}:#{value}")
        "#{PREFIX}#{kind}/#{digest}"
      end
  end
end
