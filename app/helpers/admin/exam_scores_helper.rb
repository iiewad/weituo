module Admin::ExamScoresHelper
  # 每行「修正」抽屉各自一个 frame id，避免 Turbo 把响应塞进别的行
  def exam_score_drawer_frame_id(student)
    "exam-score-drawer-frame-#{student.id}"
  end
end
