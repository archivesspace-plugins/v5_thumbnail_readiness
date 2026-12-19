require 'csv'

module V5ThumbnailReadiness
  # Report CSVs are opened in spreadsheets and uploaded again. Titles are user data: a cell starting
  # with = + - @ would run as a formula, so it is written with a leading ' and read back without it.
  module CsvFile
    FORMULA_START = /\A[=+\-@\t\r]/.freeze

    module_function

    def write(io, columns, rows)
      io.write(CSV.generate_line(columns))
      rows.each { |row| io.write(CSV.generate_line(columns.map { |column| guard(row[column]) })) }
    end

    # Rows as hashes keyed by the header. Accepts the byte order mark spreadsheets add, and leaves out empty
    # rows (spreadsheets write cleared rows as empty cells).
    def read(path)
      text = File.read(path, mode: 'r:bom|utf-8')
      raise ArgumentError, 'The file is not UTF-8 text' unless text.valid_encoding?

      table = CSV.parse(text, headers: true)
      rows = table.map { |row| row.to_h.each_with_object({}) { |(k, v), h| h[k.to_s.strip] = unguard(v.to_s.strip) if k } }
      rows.reject { |row| row.values.all?(&:empty?) }
    end

    def guard(value)
      value = value.to_s
      value =~ FORMULA_START ? "'#{value}" : value
    end

    def unguard(value)
      value.start_with?("'") && value[1..-1] =~ FORMULA_START ? value[1..-1] : value
    end
  end
end
