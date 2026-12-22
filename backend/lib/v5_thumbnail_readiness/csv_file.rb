require 'csv'

module V5ThumbnailReadiness
  # Report CSVs are opened in spreadsheets and uploaded again
  module CsvFile
    module_function

    # Marks in the header the columns the archivist fills in. Reading takes it off again.
    EDITABLE_SUFFIX = ' (editable)'.freeze

    def write(io, columns, rows, editable: [])
      io.write(CSV.generate_line(columns.map { |column| editable.include?(column) ? "#{column}#{EDITABLE_SUFFIX}" : column }))
      rows.each { |row| io.write(CSV.generate_line(columns.map { |column| row[column].to_s })) }
    end

    # Rows as hashes keyed by the header, without the (editable) marks. Accepts the byte order mark spreadsheets
    # add, and leaves out empty rows (spreadsheets write cleared rows as empty cells).
    def read(path)
      text = File.read(path, mode: 'r:bom|utf-8')
      raise ArgumentError, 'The file is not UTF-8 text' unless text.valid_encoding?

      table = CSV.parse(text, headers: true)
      rows = table.map { |row| row.to_h.each_with_object({}) { |(k, v), h| h[column(k)] = v.to_s.strip if k } }
      rows.reject { |row| row.values.all?(&:empty?) }
    end

    def column(header)
      header.to_s.strip.sub(/\s*\(editable\)\z/i, '')
    end
  end
end
