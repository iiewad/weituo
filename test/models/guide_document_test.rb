require "test_helper"

class GuideDocumentTest < ActiveSupport::TestCase
  MARKDOWN = <<~MD
    # 指南

    ## 1. 通用章节

    所有人可见。

    <!-- guide:roles=admin,manager -->
    ## 2. 管理章节

    管理员可见。

    ### 2.1 管理小节

    继承父章节。

    <!-- guide:roles=admin -->
    ### 2.2 超管小节

    仅超管可见。

    ## 3. 另一个通用章节

    所有人可见。
  MD

  test "unmarked chapters and their subsections stay visible to every role" do
    guide = GuideDocument.new(MARKDOWN, role: "grade_director")

    assert_includes guide.markdown, "## 1. 通用章节"
    assert_includes guide.markdown, "## 3. 另一个通用章节"
  end

  test "hides restricted chapters and inherited subsections from other roles" do
    guide = GuideDocument.new(MARKDOWN, role: "grade_director")

    assert_not_includes guide.markdown, "## 2. 管理章节"
    assert_not_includes guide.markdown, "### 2.1 管理小节"
    assert_not_includes guide.markdown, "管理员可见。"
    assert_not_includes guide.markdown, "继承父章节。"
    assert_not_includes guide.markdown, "仅超管可见"
    assert guide.filtered?
  end

  test "keeps a restricted chapter for an allowed role but still hides narrower subsections" do
    guide = GuideDocument.new(MARKDOWN, role: "manager")

    assert_includes guide.markdown, "## 2. 管理章节"
    assert_includes guide.markdown, "### 2.1 管理小节"
    assert_includes guide.markdown, "管理员可见。"
    assert_includes guide.markdown, "继承父章节。"
    assert_not_includes guide.markdown, "### 2.2 超管小节"
    assert_not_includes guide.markdown, "仅超管可见。"
    assert guide.filtered?
  end

  test "admin sees everything and marker lines are removed" do
    guide = GuideDocument.new(MARKDOWN, role: "admin")

    assert_includes guide.markdown, "### 2.2 超管小节"
    assert_includes guide.markdown, "仅超管可见。"
    assert_includes guide.markdown, "所有人可见。"
    assert_not_includes guide.markdown, "guide:roles"
    assert_not guide.filtered?
  end
end
