module McpApi
  module Presenter
    DEFAULT_PER_PAGE = 20
    MAX_PER_PAGE = 100

    module_function

    def rate(numerator, denominator)
      denominator.to_i.zero? ? 0.0 : (numerator.to_f / denominator).round(4)
    end

    def paginate(rows, page: nil, per_page: nil)
      page_number = [ page.to_i, 1 ].max
      page_size = per_page.to_i
      page_size = DEFAULT_PER_PAGE if page_size <= 0
      page_size = MAX_PER_PAGE if page_size > MAX_PER_PAGE
      total = rows.size
      slice = rows.slice((page_number - 1) * page_size, page_size) || []

      [ slice, { page: page_number, per_page: page_size, total:, pages: (total.to_f / page_size).ceil } ]
    end

    def payload(context, data, semester: context.semester, filters: {}, pagination: nil, warnings: [], excluded_students: nil)
      meta = {
        campuse: { id: context.campuse.id, name: context.campuse.name },
        semester: context.semester_hash(semester),
        role: context.role,
        filters: filters.compact_blank,
        reserve_min_attendances: context.campuse.reserve_min_attendances,
        excluded_students:,
        generated_at: Time.current.iso8601,
        warnings: warnings.presence
      }.compact

      { meta:, data:, pagination: }.compact
    end
  end
end
