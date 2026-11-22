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
flatten_hn.py                       parse HTML free text into rows -> staging/*.csv + quality/hn_quality_log.md
sql/hn_01_staging.sql               load the CSVs into staging.* (all TEXT, row counts checked)
sql/hn_02_clean.sql                 build clean.hn_postings, clean.hn_posting_skills, clean.hn_rejected (one transaction)
sql/hn_03_verify_and_examples.sql   final counts + before/after examples + first answers (read-only)
sql/hn_04_layoffs_join.sql          Q3 preview: layoff companies still posting on HN (needs clean.layoffs)
quality/hn_quality_log.md           every quality issue, its count, and how it was handled
query_outputs.txt                   output of hn_03_verify_and_examples.sql
pdf_section.md                      Milestone 2 report section (HN dataset)
video_notes.md                      Milestone 2 video notes
```

## Get the data

The raw JSON and the generated CSVs are not in this repository (see `.gitignore`); the scripts rebuild them.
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
for f in hn_01_staging hn_02_clean hn_03_verify_and_examples; do
  docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/$f.sql
done
```

Expected result: **raw 7,180 = clean 7,076 + rejected 104**, and 17,266 skill rows.

Once the Layoffs pipeline has been run in the same database, run the integration preview:

```
docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -f sql/hn_04_layoffs_join.sql
```

## Secrets

Never commit passwords or API keys. Keep them in environment variables or a local `.env` file; `.env` is git-ignored.
The HN API needs no key.
