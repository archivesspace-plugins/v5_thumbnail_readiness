module V5ThumbnailReadiness
  module Remediation
    # Record URIs of the CSV <=> table ids
    class RecordUris
      def initialize(db)
        @db = db
      end

      def uri_for(table, id)
        repo_id = @db[table].where(:id => id).get(:repo_id)
        "/repositories/#{repo_id}/#{table}s/#{id}"
      end

      # The URI's repository must be the record's
      def id_from_uri(uri, table)
        match = %r{\A/repositories/(\d+)/#{table}s/(\d+)\z}.match(uri.to_s)
        raise ArgumentError, "not a #{table} URI: #{uri}" unless match

        id = Integer(match[2])
        raise ArgumentError, "#{uri} not found in repository #{match[1]}" unless @db[table].where(:id => id).get(:repo_id) == Integer(match[1])

        id
      end
    end
  end
end
