module McpApi
  # 沟通记录的 MCP 输出：只暴露沟通内容、评价与关联考试成绩，不返回监护人联系方式。
  module CommunicationNotePresenter
    module_function

    def row(note, student: nil)
      student ||= note.student
      {
        note_id: note.id,
        student: {
          student_id: student.id,
          name: student.identity_label,
          grade_id: student.grade_id,
          grade: student.grade&.name
        },
        happened_at: note.happened_at.iso8601,
        semester: note.semester && {
          id: note.semester.id, name: note.semester.name, seq: note.semester.seq
        },
        channel: note.channel,
        channel_label: note.channel_label,
        score: note.score,
        score_label: note.score_label,
        warning: note.warning?,
        student_issue: note.student_issue.presence,
        parent_feedback: note.parent_feedback.presence,
        school_plan: note.school_plan.presence,
        author: note.author&.name,
        exam: note.exam_record && {
          exam_record_id: note.exam_record.id,
          exam_id: note.exam_record.exam_id,
          exam: note.exam_record.exam&.name,
          total_score: note.exam_record.total_score,
          grade_rank: note.exam_record.grade_rank
        }
      }
    end
  end
end
