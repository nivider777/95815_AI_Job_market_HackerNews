# AI Job Market — 95-815 Data Engineering Project (Team 2)

**Problem statement:** we help AI job seekers understand which skills, pay levels and employers define today's AI job market, including how layoff activity relates to current AI hiring.

| Dataset | Source | Storage |
|---|---|---|
| AI Jobs Market 2025-2026 \| Salaries | Kaggle (alitaqishah), CSV | PostgreSQL |
| Layoffs Dataset | Kaggle (swaptr), from Layoffs.fyi, CSV | PostgreSQL |
| **Hacker News "Who is hiring?" posts** | **Algolia HN Search API, JSON (HTML free text)** | **MongoDB (raw) → PostgreSQL (clean)** |

This repository contains the **Hacker News "Who is hiring?"** pipeline (raw JSON → flattened → clean), the team's semi-structured dataset.

## Repository layout

```
ingest_hn_hiring.py                 fetch 23 monthly threads from the HN API -> raw/hn_hiring/*.json (+ MongoDB)
load_raw_to_mongo.py                load the raw JSON already on disk into MongoDB (ai_jobs.hn_hiring_raw)
flatten_hn.py                       parse HTML free text into rows -> staging/*.csv + quality/hn_quality_log.md
sql/hn_01_staging.sql               load the CSVs into staging.* (all TEXT, row counts checked)
sql/hn_02_clean.sql                 build clean.hn_postings, clean.hn_posting_skills, clean.hn_rejected (one transaction)
sql/hn_03_verify_and_examples.sql   final counts + before/after examples + first answers (read-only)
sql/hn_05_serving_join_tables.sql   company_key() + serve.hn_company_postings + serve.hn_company_summary (for the layoffs join)
sql/hn_06_serving_examples.sql      checks and examples for the serving tables (read-only)
sql/hn_07_skills_analysis.sql       Q1: hn_role_family() + serve.hn_post_roles, hn_skills_by_role, hn_skill_trend
sql/hn_08_skills_examples.sql       Q1 results: role families, top and distinctive skills, 2025 vs 2026 with z-test
analysis/make_skill_charts.py       Q1 charts from exports/ -> charts/*.png (matplotlib)
sql/hn_04_layoffs_join.sql          Q3: layoff companies still posting on HN (needs serve.layoff_companies_2025_26; run last)
sql/load_hn_serving_from_csv.sql    for teammates: load the serving tables from exports/ without the HN pipeline
exports/hn_company_postings.csv     serve.hn_company_postings (6,704 rows) - one row per usable job post
exports/hn_company_summary.csv      serve.hn_company_summary (2,964 rows) - one row per company
exports/hn_post_roles.csv           serve.hn_post_roles (7,056 rows) - role family per post
exports/hn_skills_by_role.csv       serve.hn_skills_by_role (735 rows) - skill share per role family
exports/hn_skill_trend.csv          serve.hn_skill_trend (196 rows) - skill share by year, all posts and AI roles
charts/q1_skills_by_role_heatmap.png  Q1 chart: skill share by role family
charts/q1_ai_role_skill_change.png    Q1 chart: AI-role skills, 2025 vs 2026
quality/hn_quality_log.md           every quality issue, its count, and how it was handled
query_outputs.txt                   output of hn_03_verify_and_examples.sql
serving_outputs.txt                 output of hn_06_serving_examples.sql
skills_outputs.txt                  output of hn_08_skills_examples.sql
pdf_section.md                      Milestone 2 report section (HN dataset)
video_notes.md                      Milestone 2 video notes
final_video_notes.md                final video walkthrough script (HN segment)
setup_for_video.sh                  one command: start Docker databases, load raw, run the pipeline (ends ALL OK)
video_demo.sh                       during the recording: pipeline run + each stage shown, Enter between stages
```

## Get the data

The raw JSON (`raw/hn_hiring/`, 13 MB) is in this repository, so the pipeline runs without re-downloading;
the generated staging CSVs are not (see `.gitignore`) - `flatten_hn.py` rebuilds them.
Requires Python 3.10+ (standard library only; `pymongo` for the MongoDB step).

```
python ingest_hn_hiring.py --start 2025-01 --end 2026-11
```

Expected: 23 threads, 7,180 top-level posts (retrieved 2026-11-22). HN threads stay open for two weeks and posts can be
edited or deleted, so a later download of the newest months can differ slightly. On macOS with the python.org
installer, an SSL `CERTIFICATE_VERIFY_FAILED` error means you should run `Install Certificates.command` once,
or use Anaconda's `python`.

Optional — keep the raw documents in MongoDB as well:

```
docker run -d --name de-mongo -p 127.0.0.1:27017:27017 -v de_mongodata:/data/db mongo:7
pip install pymongo
python ingest_hn_hiring.py --start 2025-01 --end 2026-11 --mongo mongodb://localhost:27017
```

This loads one document per post into `ai_jobs.hn_hiring_raw` and stops if any month's count differs from the API.
To load raw files you already downloaded (no re-download, so counts stay identical), use
`python load_raw_to_mongo.py --mongo mongodb://localhost:27017` instead.

## Run

Flatten the raw JSON (stops with an error if raw ≠ accepted + rejected):

```
python flatten_hn.py
```

Requires Docker. Choose a password in your own shell, so it is never stored in a file
(if you already run the team's `de-postgres` container, skip this and reuse it):

```
export PGPASSWORD='choose-a-password'
docker run -d --name de-postgres -e POSTGRES_PASSWORD="$PGPASSWORD" -e POSTGRES_DB=ai_jobs \
  -p 127.0.0.1:5432:5432 -v de_pgdata:/var/lib/postgresql/data -v "$PWD":/project:ro postgres:16
```

Run the scripts in order (each can be rerun). `-w /project` lets `\copy` find `staging/*.csv`:

```
for f in hn_01_staging hn_02_clean hn_03_verify_and_examples hn_05_serving_join_tables hn_06_serving_examples hn_07_skills_analysis; do
  docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/$f.sql
done
```

Expected result: **raw 7,180 = clean 7,056 + rejected 124**, 17,244 skill rows (49 skills), and
**6,704 serving posts from 2,964 companies** (352 posts whose "company" is a sentence, a role,
a location or anonymous are kept in clean but left out of the join).

To regenerate the saved outputs and the CSV exports:

```
docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -f sql/hn_03_verify_and_examples.sql > query_outputs.txt
docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -f sql/hn_06_serving_examples.sql > serving_outputs.txt
docker exec -i de-postgres psql -U postgres -d ai_jobs -c "\copy (SELECT * FROM serve.hn_company_postings ORDER BY post_id) TO STDOUT WITH (FORMAT csv, HEADER true)" > exports/hn_company_postings.csv
docker exec -i de-postgres psql -U postgres -d ai_jobs -c "\copy (SELECT * FROM serve.hn_company_summary ORDER BY company_key) TO STDOUT WITH (FORMAT csv, HEADER true)" > exports/hn_company_summary.csv
```

## Question 1: skills by role

`sql/hn_07_skills_analysis.sql` assigns each post a **role family** with keyword rules on the first role
in its title (`public.hn_role_family()`; a title that names two families becomes `multiple_roles`, no
title becomes `unknown`), then builds three serving tables: `serve.hn_post_roles`,
`serve.hn_skills_by_role` (share of each family's posts naming each skill, plus lift vs all posts) and
`serve.hn_skill_trend` (share by year for all posts and for AI-role posts). The script fails unless the
family counts add up to 7,056 posts and the skill counts add up to the bridge table.

```
docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -f sql/hn_08_skills_examples.sql > skills_outputs.txt
for t in hn_post_roles hn_skills_by_role hn_skill_trend; do
  docker exec -i de-postgres psql -U postgres -d ai_jobs -c "\copy (SELECT * FROM serve.$t ORDER BY 1,2,3) TO STDOUT WITH (FORMAT csv, HEADER true)" > exports/$t.csv
done
python analysis/make_skill_charts.py
```

## For the layoffs join (teammates)

You do not need to run the HN pipeline. In the database that already has the Layoffs pipeline
(`serve.layoff_companies_2025_26`, from the Layoffs repo's `sql/05_serve.sql`), load the HN serving tables
from the CSVs in `exports/`, then run the join:

```
docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/load_hn_serving_from_csv.sql
docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -f sql/hn_04_layoffs_join.sql > join_outputs.txt
```

**Join rule.** The two repos build `company_key` differently: Layoffs uses lower-case letters and digits only
("Monday.com" -> `mondaycom`); HN's `public.company_key(name)` also drops parentheticals such as "(YC S22)",
", anything", legal suffixes (Inc, LLC, GmbH...) and domains (.com, .ai, .io...) -> `monday`. `hn_04` therefore
matches a layoff company when either its own key or `public.company_key(company)` equals the HN key; both are
exact matches on normalized names. Matches whose key has 4 or fewer characters (`key_is_short`) should be checked
by hand with the `hn_url` column. Sections: J1 coverage, J2 match review list, J3 posts after each company's last
layoff, J4 by industry, J5 by funding stage group.

| table | grain | key columns |
|---|---|---|
| `serve.hn_company_postings` | one usable job post | `company_key`, `posted_date`, `is_ai_role`, `ai_category`, `role_title`, `hn_url` |
| `serve.hn_company_summary` | one company | `company_key`, `n_posts`, `n_ai_role_posts`, `first_posted`, `last_posted`, `first_ai_role_post` |

## Recording the video (only Docker needed)

```
bash setup_for_video.sh   # once: containers hn-postgres (port 5433) and hn-mongo (port 27018), raw load, pipeline -> ALL OK
bash video_demo.sh        # during the recording: pipeline, then raw / staging / clean / serving, Enter between stages
```

## Secrets

Never commit passwords or API keys. Keep them in environment variables or a local `.env` file; `.env` is git-ignored.
The HN API needs no key.
