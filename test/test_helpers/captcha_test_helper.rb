module CaptchaTestHelper
  def with_captcha_code(code)
    original = Captcha.method(:generate_code)
    Captcha.define_singleton_method(:generate_code) { code }
    yield
  ensure
    Captcha.define_singleton_method(:generate_code, original)
  end
end
