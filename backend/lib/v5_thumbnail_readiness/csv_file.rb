require 'csv'

module V5ThumbnailReadiness
  # Report CSVs are opened in spreadsheets and uploaded again
  module CsvFile
    module_function

    def write(io, columns, rows)
      io.write(CSV.generate_line(columns))
      rows.each { |row| io.write(CSV.generate_line(columns.map { |column| row[column].to_s })) }
    end

    # Rows as hashes keyed by the header. Accepts the byte order mark spreadsheets add, and leaves out empty
    # rows (spreadsheets write cleared rows as empty cells).
    def read(path)
      text = File.read(path, mode: 'r:bom|utf-8')
      raise ArgumentError, 'The file is not UTF-8 text' unless text.valid_encoding?

      table = CSV.parse(text, headers: true)
      rows = table.map { |row| row.to_h.each_with_object({}) { |(k, v), h| h[k.to_s.strip] = v.to_s.strip if k } }
      rows.reject { |row| row.values.all?(&:empty?) }
    end
  end
end
