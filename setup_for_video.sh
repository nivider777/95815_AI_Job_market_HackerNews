#!/usr/bin/env bash
# setup_for_video.sh - one-time setup before recording the video walkthrough.
# Needs only Docker Desktop (running). Run from the repository folder:   bash setup_for_video.sh
#
# Starts two containers (separate names/ports, so they do not clash with other databases):
#   hn-postgres  PostgreSQL 16   localhost:5433   user postgres / password postgres / database ai_jobs
#   hn-mongo     MongoDB 7       localhost:27018
# then loads the raw posts into MongoDB, flattens them (Python runs in a container too) and runs
# the SQL pipeline. Rerunnable. Ends with "ALL OK".
set -euo pipefail
cd "$(dirname "$0")"

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
fail() { printf '\n\033[31mSTOPPED: %s\033[0m\n' "$*"; exit 1; }

command -v docker >/dev/null 2>&1 || fail "Docker is not installed. Install Docker Desktop, open it, and run this again."
docker info >/dev/null 2>&1 || fail "Docker is not running. Open Docker Desktop, wait until it says it is running, and run this again."
[ -f raw/hn_hiring/manifest.json ] || fail "raw/hn_hiring/ is missing. Run this from the cloned repository folder."

NET=hn-net
docker network inspect "$NET" >/dev/null 2>&1 || docker network create "$NET" >/dev/null

start_or_create() {   # name, then docker run arguments
    local name=$1; shift
    if docker ps -a --format '{{.Names}}' | grep -qx "$name"; then
        docker start "$name" >/dev/null
    else
        docker run -d --name "$name" --network "$NET" "$@" >/dev/null
    fi
}

say "1/5  Starting the databases (first run downloads the images, ~1-2 min)"
start_or_create hn-mongo -p 127.0.0.1:27018:27017 mongo:7
start_or_create hn-postgres -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=ai_jobs \
    -p 127.0.0.1:5433:5432 -v "$PWD":/project:ro postgres:16

# wait until PostgreSQL accepts queries (its first start restarts once after initialising)
for i in $(seq 1 60); do
    if docker exec hn-postgres psql -U postgres -d ai_jobs -Atc "select 1" >/dev/null 2>&1; then
        sleep 3
        docker exec hn-postgres psql -U postgres -d ai_jobs -Atc "select 1" >/dev/null 2>&1 && break
    fi
    sleep 2
    [ "$i" = 60 ] && fail "PostgreSQL did not start. Check the hn-postgres container in Docker Desktop."
done
for i in $(seq 1 30); do
    docker exec hn-mongo mongosh --quiet --eval "db.runCommand({ping:1}).ok" >/dev/null 2>&1 && break
    sleep 2
    [ "$i" = 30 ] && fail "MongoDB did not start. Check the hn-mongo container in Docker Desktop."
done
echo "databases are up"

say "2/5  Raw posts -> MongoDB, and flattening (Python in a container)"
docker run --rm --network "$NET" -v "$PWD":/work -w /work python:3.12-slim sh -c \
    "pip install -q --disable-pip-version-check --root-user-action=ignore pymongo && \
     python load_raw_to_mongo.py --mongo mongodb://hn-mongo:27017 | tail -1 && \
     python flatten_hn.py" || fail "Python step failed (see the message above)."

say "3/5  SQL pipeline: staging -> clean -> serving -> skills analysis"
for f in hn_01_staging hn_02_clean hn_05_serving_join_tables hn_07_skills_analysis; do
    out=$(docker exec -w /project hn-postgres psql -U postgres -d ai_jobs -q -v ON_ERROR_STOP=1 -f "sql/$f.sql" 2>&1) \
        || { echo "$out"; fail "sql/$f.sql failed (see above)."; }
    echo "$out" | grep -E "NOTICE: .*OK" | sed 's/.*NOTICE: */  /'
done

say "4/5  Final checks"
q() { docker exec hn-postgres psql -U postgres -d ai_jobs -Atc "$1"; }
mongo_n=$(docker exec hn-mongo mongosh ai_jobs --quiet --eval "db.hn_hiring_raw.countDocuments()")
clean_n=$(q "select count(*) from clean.hn_postings")
rej_n=$(q "select count(*) from clean.hn_rejected")
serve_n=$(q "select count(*) from serve.hn_company_postings")
fam_n=$(q "select count(*) from serve.hn_post_roles")
printf '  MongoDB raw documents   %s\n  clean posts             %s\n  rejected posts          %s\n  serving posts           %s\n  posts with role family  %s\n' \
    "$mongo_n" "$clean_n" "$rej_n" "$serve_n" "$fam_n"
[ "$mongo_n" = 7180 ] && [ "$clean_n" = 7056 ] && [ "$rej_n" = 124 ] && [ "$serve_n" = 6704 ] && [ "$fam_n" = 7056 ] \
    || fail "counts differ from the expected 7180 / 7056 / 124 / 6704 / 7056."

say "5/5  ALL OK - ready to record. During the recording run:  bash video_demo.sh"
