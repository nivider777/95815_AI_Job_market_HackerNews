# Final Video Walkthrough — Hacker News "Who is hiring?" segment

Script for the HN part of the final video walkthrough (rubric C1: data at each stage; C2: the system works).
`video_notes.md` is the older Milestone 2 version; use this file for the final video.

- **Target length:** about 4–4.5 minutes (~580 words of narration)
- **Covers:** raw (JSON + MongoDB) → staging → clean → serving, quality issues, scripts running, Q1 findings
- **Ends** where the HN–Layoffs join segment (Question 3) begins

## Before recording (one-time setup, ~5 min)

1. Docker Desktop running. Start both containers:
   ```
   docker start ai_jobs_pg de-mongo
   ```
   (`ai_jobs_pg` = PostgreSQL 16 with this folder mounted at `/work`; `de-mongo` = MongoDB 7.
   On a fresh machine, create them with the `docker run` commands in the README.)
2. Open Terminal in the project folder and activate the Python environment:
   ```
   cd ~/Desktop/Data_engineering_group_project
   conda activate trackb
   ```
3. Dry-run the SQL scripts once so the recording shows clean output (they drop and rebuild their own tables):
   ```
   for f in hn_01_staging hn_02_clean hn_05_serving_join_tables hn_07_skills_analysis; do docker exec -w /work ai_jobs_pg psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/$f.sql; done
   ```
4. Open these tabs/windows in advance:
   - Browser: https://news.ycombinator.com/submitted?id=whoishiring and one thread, e.g. https://news.ycombinator.com/item?id=50338728
   - VS Code: `ingest_hn_hiring.py`, `raw/hn_hiring/2026-11_50338728.json`, `flatten_hn.py`,
     `quality/hn_quality_log.md`, `sql/hn_02_clean.sql`, `sql/hn_05_serving_join_tables.sql`,
     `sql/hn_07_skills_analysis.sql`, `query_outputs.txt`, `serving_outputs.txt`, `skills_outputs.txt`
   - MongoDB Compass connected to `mongodb://localhost:27017`
   - Finder: `charts/`
5. Make the Terminal font large (Cmd +) so output is readable in the recording.

---

## Scene 1: Source (~20 s)

**Shown:** the `whoishiring` submissions page, then one "Who is hiring?" thread scrolled to show 2–3 posts.

**Narration:**
> Our semi-structured dataset is Hacker News' monthly "Who is hiring?" thread. Each month, companies reply with
> one free-text comment per job post. We took every thread from January 2025 to November 2026 — 23 threads and
> 7,180 job posts — to answer which skills AI job posts ask for and how they differ by role, and to supply the
> hiring side of our layoffs question.

## Scene 2: Raw data and ingestion (~40 s)

**Shown:** `ingest_hn_hiring.py` (the two API calls: `search_by_date` and `items/<id>`); the raw JSON file folded to
show story → `children` (posts) → `children` (replies), with `text` as HTML; then run the loader:
```
python load_raw_to_mongo.py --mongo mongodb://localhost:27017
```
Then MongoDB Compass: `ai_jobs → hn_hiring_raw`, open one document.

**Narration:**
> Ingestion is a Python script calling the public Algolia Hacker News API. Each thread comes back as one nested
> JSON document: the thread, its posts, and the replies under each post. All the job information is inside an
> HTML text field. We keep the raw JSON exactly as returned, as files and in MongoDB, one document per post, because
> the nesting and fields vary from post to post. The loader stops if any month's count differs from the manifest —
> here it ends with 7,180 documents, matching.

## Scene 3: Flattening and quality issues (~50 s)

**Shown:** run `python flatten_hn.py` (output line: raw 7180 → accepted 7056 + rejected 124); scroll `flatten_hn.py`
to `split_header`, `clean_company`, `parse_salary`, `SKILLS`; then `quality/hn_quality_log.md`, the issue table.

**Narration:**
> Flattening is rule-based Python: regular expressions, no AI model. About 90 percent of posts start with an
> informal "Company | Location | Role" header; the rest are prose or use dashes, so the parser has fallbacks. The
> quality log lists 33 issue types. The biggest: salary is missing in 76 percent of posts, and funding figures like
> "raised $20 million" looked like salaries, so amounts followed by M or B are skipped. 1,410 company names needed
> normalizing — YC tags, ".com", links — and some posts weren't jobs at all: job seekers, filled positions, flagged
> comments. Nothing is imputed. 7,056 posts are kept and 124 rejected, each with its reason.

## Scene 4: Staging and clean layers in PostgreSQL (~45 s)

**Shown:** run
```
docker exec -w /work ai_jobs_pg psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/hn_01_staging.sql
docker exec -w /work ai_jobs_pg psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/hn_02_clean.sql
docker exec ai_jobs_pg psql -U postgres -d ai_jobs -c '\d clean.hn_postings'
```
Point at the two NOTICE lines. Then `query_outputs.txt` sections **V1** (reconciliation), **E1** (header → columns),
**E3** (company normalization), **E6** (funding not read as salary), **E9** (rejected by reason).

**Narration:**
> The flattened CSVs load into a staging schema where every column is text, so nothing is rejected on load, and the
> script checks the row counts. The clean script then casts types and adds primary and foreign keys and CHECK
> constraints in one transaction. It fails unless raw equals clean plus rejected: 7,180 equals 7,056 plus 124. These
> examples show a header split into columns, company names normalized, and a "raised $50M" post where the funding
> figure was skipped and the real salary range kept.

## Scene 5: Serving layer for the layoffs join (~40 s)

**Shown:** run
```
docker exec -w /work ai_jobs_pg psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/hn_05_serving_join_tables.sql
```
Point at the NOTICE. Then `serving_outputs.txt` sections **S2** (names left out of the join), **S3** (key function on
layoffs-style names), **S4** (headers repaired); then open `exports/hn_company_postings.csv`.

**Narration:**
> For the layoffs question, the clean table is per post but the join is per company. The serving step builds one
> table of 6,704 usable posts and one of 2,964 companies, each with posting dates and an AI-role flag. Matching
> company names across datasets is the hard part, so a single SQL function, company_key, normalizes names the same way
> on both sides — "Monday.com" and "HubSpot, Inc." become monday and hubspot. 352 posts whose "company" was really a
> role, a location or "Stealth" stay in the clean table but are left out of the join.

## Scene 6: Question 1 analysis and findings (~55 s)

**Shown:** run
```
docker exec -w /work ai_jobs_pg psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/hn_07_skills_analysis.sql
python analysis/make_skill_charts.py
open charts/q1_skills_by_role_heatmap.png charts/q1_ai_role_skill_change.png
```
Point at the NOTICE ("skills OK: 7056 posts in 15 role families, 49 skills…"); briefly show the `hn_role_family()`
keyword rules in `hn_07_skills_analysis.sql`; `skills_outputs.txt` sections **K4** and **K7**; then the two charts.

**Narration:**
> For Question 1, a SQL function puts each post into a role family using keyword rules on its job title, and
> serving tables give the share of each family's posts that name each skill. The script fails unless every count adds
> back up. The heatmap shows each role has its own signature: data engineers stand out on Airflow and dbt, mobile on
> Swift and React Native, DevOps on Terraform and Kubernetes, and ML engineers on fine-tuning, PyTorch and RAG.
> Python is common to almost all of them. Over time, AI-role posts mentioning AI agents rose from 21 to 31 percent,
> and RAG from 4 to 10 percent — both significant by a z-test — while general "LLM" mentions stayed flat at about
> 30 percent. The HN serving tables now hand off to the layoffs join.

*(The HN–Layoffs join segment continues from here.)*

---

## Commands used (in order)

```
docker start ai_jobs_pg de-mongo
cd ~/Desktop/Data_engineering_group_project
conda activate trackb
python load_raw_to_mongo.py --mongo mongodb://localhost:27017
python flatten_hn.py
docker exec -w /work ai_jobs_pg psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/hn_01_staging.sql
docker exec -w /work ai_jobs_pg psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/hn_02_clean.sql
docker exec ai_jobs_pg psql -U postgres -d ai_jobs -c '\d clean.hn_postings'
docker exec -w /work ai_jobs_pg psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/hn_05_serving_join_tables.sql
docker exec -w /work ai_jobs_pg psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/hn_07_skills_analysis.sql
python analysis/make_skill_charts.py
open charts/q1_skills_by_role_heatmap.png charts/q1_ai_role_skill_change.png
```

If you record from the team's `de-postgres` container instead (README setup), replace
`docker exec -w /work ai_jobs_pg` with `docker exec -i -w /project de-postgres`.

## For the join segment (Question 3)

The join script is `sql/hn_04_layoffs_join.sql`. It needs Yu-Hsuan's `serve.layoff_companies_2025_26` and this
repo's serving tables in the same database (load ours with `sql/load_hn_serving_from_csv.sql`). The two repos build
`company_key` differently (Layoffs: lower-case letters and digits only, "Monday.com" → `mondaycom`; HN: also drops
domains, legal suffixes and parentheticals → `monday`), so the script matches on either rule. Sections J1–J5 give
coverage, a name-by-name review list, posts after each company's last layoff, and the results by industry and
funding stage.

## Key numbers

| Metric | Value | Scene / source |
|---|---|---|
| Threads / months | 23 / Jan 2025 – Nov 2026 | 1, manifest |
| Raw top-level posts | 7,180 (223–410 per month) | 1–2, `load_raw_to_mongo.py` |
| MongoDB documents | 7,180 in `ai_jobs.hn_hiring_raw` | 2 |
| Pipe-separated headers | 6,386 (90.5%) | 3, E2 |
| Quality issue types logged | 33 | 3, `hn_quality_log.md` |
| Salary missing / parsed | 76% / 1,662 posts | 3, V3 |
| Company names normalized | 1,410 | 3, quality log |
| Clean / rejected | 7,056 / 124 (raw = clean + rejected ✔) | 4, V1 |
| Rejected by reason | not a job post 72, job seeker 25, flagged 9, duplicate 7, filled 6, no name 4, deleted 1 | 4, E9 |
| Skill rows / skills | 17,244 / 49 | 4, V1 |
| Serving posts / companies | 6,704 / 2,964 | 5, S1 |
| Names left out of the join | 352 (176 sentences, 90 anonymous, 86 role/location) | 5, S2 |
| Companies with an AI-role post | 618 | 5, S1 |
| Role families | 15 (11 keyword families + general, multiple, unknown, other) | 6, K1 |
| Distinctive skills | data eng: Airflow, dbt (~20×); mobile: Swift, React Native; DevOps: Terraform, Kubernetes; ML/AI: fine-tuning, PyTorch, RAG | 6, K4 |
| AI-role posts naming AI agents | 20.8% → 30.5% (z = 3.75) | 6, K7 |
| AI-role posts naming RAG | 3.6% → 9.8% (z = 4.18) | 6, K7 |
| AI-role posts naming LLM | 30.4% → 28.3% (not significant) | 6, K7 |
