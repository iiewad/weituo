module Admin::ExamScoresHelper
  # 每行「修正」抽屉各自一个 frame id，避免 Turbo 把响应塞进别的行
  def exam_score_drawer_frame_id(student)
    "exam-score-drawer-frame-#{student.id}"
  end

  # 列表与抽屉共用的分数格式：去掉无意义的尾随 0，空值显示 —
  def exam_score_text(value)
    value.nil? ? "—" : number_with_precision(value, precision: 2, strip_insignificant_zeros: true)
  end
end
