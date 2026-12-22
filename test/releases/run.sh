#!/usr/bin/env bash
# Tests the plugin on ArchivesSpace releases: a fresh database per release, seeded and checked by spec/release.
#   ./run.sh [VERSION...]   default: 3.4.1 3.5.1 4.0.0 4.2.1, then 5.0.0-RC1 on the last database (spec/v5)
#                           (V5_CHECK=0 skips it)
#   ./run.sh try VERSION [--seed]
#                           start VERSION with the plugin and leave it running (http://localhost:8080, admin / admin).
#                           --seed adds the records of seed.rb, the cases of the specification
#   ./run.sh down           stop everything and delete the test data
# A second stack next to a running one: TEST_PROJECT=name BACKEND_PORT=.. STAFF_PORT=.. PUBLIC_PORT=.. ./run.sh ...
set -euo pipefail
cd "$(dirname "$0")"

PROJECT=${TEST_PROJECT:-v5_thumbnail_readiness_test}
DC=(docker compose -p "$PROJECT")
V5=5.0.0-RC1
# Over TCP: the server MySQL runs while it sets up a new volume only listens on its socket
sql() { "${DC[@]}" exec -T -e MYSQL_PWD=123456 db mysql -h127.0.0.1 -uroot -N "$@"; }

wait_for() { # url, label
  printf 'Waiting for %s ' "$2"
  local deadline=$((SECONDS + 1800))
  until "${DC[@]}" exec -T app wget -q -O /dev/null "$1" 2>/dev/null; do
    if [[ -z $("${DC[@]}" ps -q --status running app) ]]; then
      echo " app stopped:"; "${DC[@]}" logs --tail 60 app; return 1
    fi
    if ((SECONDS > deadline)); then
      echo " timed out:"; "${DC[@]}" logs --tail 60 app; return 1
    fi
    printf .; sleep 5
  done
  echo ' up'
}

# Starts the release with the plugin on database db_name (created empty unless keep=keep)
start_version() {
  local version=$1 db_name=$2 keep=${3:-}
  "${DC[@]}" up -d db
  local deadline=$((SECONDS + 600))
  until sql -e 'select 1' >/dev/null 2>&1; do
    ((SECONDS < deadline)) || { echo "MySQL did not start:"; "${DC[@]}" logs --tail 40 db; return 1; }
    sleep 2
  done
  # set -e does not apply here (callers run this in an if)
  sql -e "GRANT ALL ON *.* TO 'as'@'%'" || { echo "MySQL: granting the as user failed"; return 1; }
  [[ $keep == keep ]] || sql -e "DROP DATABASE IF EXISTS $db_name; CREATE DATABASE $db_name CHARACTER SET utf8mb4" ||
    { echo "MySQL: creating $db_name failed"; return 1; }
  "${DC[@]}" rm -sf app solr >/dev/null 2>&1 || true
  ASPACE_VERSION=$version DB_NAME=$db_name "${DC[@]}" up -d solr app
  wait_for http://localhost:8089/ "ArchivesSpace $version"
}

ruby_check() { # script [env...]
  docker run --rm --network "${PROJECT}_default" -e BACKEND_URL=http://app:8089 "${@:2}" -v "$PWD:/t:ro" ruby:3.3-alpine ruby "/t/$1"
}

# spec directory, run in file and definition order: each group changes the records the next ones see.
# The rspec gem is kept in the v5tr_gems volume, so it is installed once.
rspec_check() {
  docker run --rm --network "${PROJECT}_default" -e BACKEND_URL=http://app:8089 -v "$PWD:/t:ro" -v v5tr_gems:/usr/local/bundle \
    -w /t ruby:3.3-alpine sh -c 'gem list -i rspec >/dev/null || gem install --no-document rspec >/dev/null
                                 rspec --order defined --format documentation "$0"' "$1"
}

case ${1:-} in
  down)
    "${DC[@]}" down -v
    ;;
  try)
    [[ -n ${2:-} && ${3:---seed} == --seed ]] || { echo "Usage: $0 try VERSION [--seed]"; exit 1; }
    start_version "$2" "try_${2//[.-]/_}"
    wait_for http://localhost:8080/ "the staff interface"
    [[ -z ${3:-} ]] || ruby_check seed.rb
    echo "ArchivesSpace $2 with the plugin: http://localhost:${STAFF_PORT:-8080} (admin / admin). Stop: $0 down"
    ;;
  *)
    versions=("${@:-3.4.1 3.5.1 4.0.0 4.2.1}")
    read -r -a versions <<< "${versions[*]}"
    results=()
    last=
    for version in "${versions[@]}"; do
      echo; echo "== ArchivesSpace $version"
      db_name="v_${version//[.-]/_}"
      if start_version "$version" "$db_name" && rspec_check spec/release; then
        results+=("$version: passed"); last=$db_name
      else
        results+=("$version: FAILED")
      fi
    done

    if [[ -n $last && ${V5_CHECK:-1} == 1 ]]; then
      echo; echo "== $V5 on the $last database (upgraded)"
      if start_version "$V5" "$last" keep && rspec_check spec/v5; then
        results+=("$V5: passed")
      else
        results+=("$V5: FAILED")
      fi
    fi

    "${DC[@]}" stop app solr >/dev/null 2>&1 || true
    echo; printf '%s\n' "${results[@]}"
    [[ "${results[*]}" != *FAILED* ]]
    ;;
esac
