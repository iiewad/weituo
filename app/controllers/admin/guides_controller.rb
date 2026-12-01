class Admin::GuidesController < AdminController
  # 新手引导：用户完成或关闭向导后记录时间，之后不再自动弹出
  def complete
    Current.user.update!(guide_completed_at: Time.current)

    respond_to do |format|
      format.json { head :ok }
      format.html { redirect_back fallback_location: root_path, notice: "已关闭使用指引" }
    end
  end

  def show
    markdown = Redcarpet::Markdown.new(
      Redcarpet::Render::HTML.new(with_toc_data: false, hard_wrap: false),
      tables: true,
      autolink: true,
      fenced_code_blocks: true,
      strikethrough: true
    )
    @guide = GuideDocument.new(File.read(Rails.root.join("docs/user_guide.md")), role: access.role)
    html = markdown.render(@guide.markdown)

    fragment = Nokogiri::HTML::DocumentFragment.parse(html)
    fragment.at_css("h1")&.remove

    @toc = fragment.css("h2").each_with_index.map do |heading, index|
      id = "guide-section-#{index + 1}"
      heading["id"] = id
      [ heading.text, id ]
    end
    @guide_html = ActionController::Base.helpers.sanitize(
      fragment.to_html,
      tags: %w[h2 h3 h4 p ul ol li table thead tbody tr th td blockquote pre code a strong em hr br del],
      attributes: %w[href id title]
    )
  end
end
