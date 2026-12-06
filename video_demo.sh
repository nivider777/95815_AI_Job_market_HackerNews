#!/usr/bin/env bash
# video_demo.sh - run DURING the recording (after setup_for_video.sh has printed ALL OK).
# Shows the pipeline running, then one stage at a time (raw, staging, clean, serving),
# waiting for Enter between stages so the narration can be read at your own pace.
set -uo pipefail
cd "$(dirname "$0")"

PSQL=(docker exec -w /project hn-postgres psql -U postgres -d ai_jobs -P footer=off)
title() { clear; printf '\n\033[1m=== %s ===\033[0m\n\n' "$*"; }
pause() { echo; read -r -p "   [press Enter for the next stage]" _; }

docker ps --format '{{.Names}}' | grep -qx hn-postgres || { echo "Run: bash setup_for_video.sh  (the databases are not running)"; exit 1; }
docker ps --format '{{.Names}}' | grep -qx hn-mongo    || { echo "Run: bash setup_for_video.sh  (the databases are not running)"; exit 1; }

# ------------------------------------------------------------------ 1. pipeline
title "1. PIPELINE  Python flattening, then SQL: staging -> clean -> serving -> skills"
echo "running flatten_hn.py (Python, in a container)"
docker run --rm -v "$PWD":/work -w /work python:3.12-slim python flatten_hn.py 2>&1 | sed 's/^/   /'
echo
for f in hn_01_staging hn_02_clean hn_05_serving_join_tables hn_07_skills_analysis; do
    echo "running sql/$f.sql"
    "${PSQL[@]}" -q -v ON_ERROR_STOP=1 -f "sql/$f.sql" 2>&1 | grep -E "NOTICE: .*OK|ERROR" | sed 's/.*NOTICE: */   /'
done
pause

# ------------------------------------------------------------------ 2. raw (MongoDB)
title "2. RAW  MongoDB  ai_jobs.hn_hiring_raw  (one document per post, as returned by the API)"
docker exec hn-mongo mongosh ai_jobs --quiet --eval '
  print("documents in collection:", db.hn_hiring_raw.countDocuments());
  print("");
  const d = db.hn_hiring_raw.findOne({ _thread_month: "2026-11" });
  printjson({
    id: d.id, author: d.author, created_at: d.created_at, parent_thread: d.story_id,
    text: d.text.slice(0, 350) + " ...",
    replies_nested_inside: (d.children || []).length,
    fields: Object.keys(d)
  });'
pause

# ------------------------------------------------------------------ 3. staging
title "3. STAGING  staging.hn_postings  (flattened, every column stored as TEXT)"
"${PSQL[@]}" -c "SELECT column_name, data_type FROM information_schema.columns
                 WHERE table_schema = 'staging' AND table_name = 'hn_postings'
                 AND column_name IN ('post_id','posted_at','company_name','role_title','salary_min','is_ai_role')
                 ORDER BY ordinal_position;"
"${PSQL[@]}" -c "SELECT post_id, posted_at, left(company_name, 22) AS company_name, left(role_title, 30) AS role_title,
                        salary_min, is_ai_role
                 FROM staging.hn_postings WHERE company_flag IS NULL AND role_title IS NOT NULL
                 ORDER BY post_id DESC LIMIT 5;"
pause

# ------------------------------------------------------------------ 4. clean
title "4. CLEAN  clean.hn_postings  (typed, keys, CHECK constraints; raw = clean + rejected)"
"${PSQL[@]}" -c "SELECT column_name, data_type FROM information_schema.columns
                 WHERE table_schema = 'clean' AND table_name = 'hn_postings'
                 AND column_name IN ('post_id','posted_at','company_name','role_title','salary_min','is_ai_role')
                 ORDER BY ordinal_position;"
"${PSQL[@]}" -c "SELECT post_id, posted_at::date AS posted, left(company_name, 18) AS company,
                        left(role_title, 26) AS role_title, salary_annual_min, salary_currency AS cur,
                        is_ai_role, ai_category
                 FROM clean.hn_postings WHERE company_flag IS NULL AND role_title IS NOT NULL
                 ORDER BY post_id DESC LIMIT 5;"
"${PSQL[@]}" -c "SELECT contype AS type, count(*) AS constraints FROM pg_constraint
                 WHERE conrelid = 'clean.hn_postings'::regclass GROUP BY 1 ORDER BY 1;"
echo "   (p = primary key, c = CHECK)"
"${PSQL[@]}" -c "SELECT 7180 AS raw_posts, (SELECT count(*) FROM clean.hn_postings) AS clean_posts,
                        (SELECT count(*) FROM clean.hn_rejected) AS rejected_posts;"
"${PSQL[@]}" -c "SELECT reason, count(*) AS posts FROM clean.hn_rejected GROUP BY 1 ORDER BY 2 DESC;"
pause

# ------------------------------------------------------------------ 5. serving
title "5. SERVING  tables the analysis reads"
echo "serve.hn_company_summary - one row per company (for the layoffs join):"
"${PSQL[@]}" -c "SELECT company_name, company_key, n_posts, n_ai_role_posts, first_posted, last_posted
                 FROM serve.hn_company_summary ORDER BY n_posts DESC, company_name LIMIT 5;"
echo "serve.hn_skills_by_role - share of each role's posts naming each skill (Question 1):"
"${PSQL[@]}" -c "SELECT role_family, skill, pct_posts AS pct_of_posts, lift AS times_overall_rate
                 FROM serve.hn_skills_by_role
                 WHERE (role_family, skill) IN (('data_engineer','Airflow'), ('data_engineer','dbt'),
                        ('mobile','Swift'), ('devops_infra_security','Terraform'),
                        ('ml_ai_engineer','PyTorch'), ('ml_ai_engineer','RAG'))
                 ORDER BY lift DESC;"
echo
echo "   Done."
