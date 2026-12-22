{
  :schema => {
    "$schema" => "http://www.archivesspace.org/archivesspace.json",
    "version" => 1,
    "type" => "object",

    "properties" => {
      "report" => {
        "type" => "string",
        "enum" => ["multiple_thumbnails", "resource_cover", "publication_mismatch", "accession_representatives"],
        "ifmissing" => "error"
      },
      "scope" => {
        "type" => "string",
        "enum" => ["all", "repository"],
        "default" => "all"
      },
      "format" => {
        "type" => "string",
        "enum" => ["csv"],
        "default" => "csv"
      }
    }
  }
}
