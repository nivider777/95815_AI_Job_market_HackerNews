# Dataset 3 — Hacker News "Who is hiring?" posts (semi-structured)

## Source

Our semi-structured dataset is every job post from the monthly Hacker News "Ask HN: Who is hiring?" threads, January 2025 to November 2026. On the first weekday of each month, the [whoishiring](https://news.ycombinator.com/submitted?id=whoishiring) account opens a thread, and companies reply with one free-text comment per job post.

- **Provider:** Hacker News (Y Combinator), retrieved via the public [Algolia HN Search API](https://hn.algolia.com/api). No key or login is needed.
- **Retrieval:** `ingest_hn_hiring.py` found all 23 threads through `/search_by_date?tags=story,author_whoishiring`. It then downloaded each thread whole through `/items/<story_id>`.
- **Retrieved:** 2026-11-22, as 23 JSON files (13 MB) plus a manifest.
- **Rights:** the posts are public, and the text belongs to the original posters. We use them for non-commercial course analysis only.

## Size and Structure

The raw data has 7,180 top-level job posts across 23 monthly threads (223 to 410 posts per month), plus 2,273 nested replies. Each thread is one nested JSON document:

- **Thread (story):** `id`, `title`, `author`, `created_at`, `children`.
- **Each post (top-level child):** `id`, `author`, `created_at`, `created_at_i`, `parent_id`, `story_id`, `text`, `children`. The replies to it sit inside `children`.
- **`text`:** free-form HTML (`<p>`, `<a>`, `<i>`, `<pre>`, `<code>`, HTML entities). This holds all the job information. By convention its first line is `Company | Location | Role | Full-time | Salary | URL`, but the fields, their order and the separators vary from post to post.

After flattening, the data becomes three relational tables:

| table | rows | grain |
|---|---|---|
| `clean.hn_postings` | 7,056 | one job post, 31 columns |
| `clean.hn_posting_skills` | 17,244 | one (post, skill) pair; 49 skills in 5 categories |
| `clean.hn_rejected` | 124 | one excluded post, with its reason |

## Relevance

This dataset is the main source for Question 1 and the second half of Question 3. It is also the team's required semi-structured dataset.

- **Question 1 (skills by role):** we pulled skills out of each post's text and flagged AI roles, so we can compare skill frequencies between AI roles and other roles, month by month. 1,122 posts (15.9%) are AI roles.
- **Question 3 (layoffs → still hiring?):** `company_key` (lowercase letters and digits only) is matched against layoffs company names normalized the same way in SQL. This lets us check whether a company with a 2025–2026 layoff posted on HN after its layoff date, and whether those posts were AI roles. Industry and funding stage come from the layoffs table.
- **Question 2 (pay):** 1,662 posts state a salary, so HN offers a cross-check on pay against the salary dataset.
- **Coverage:** the months match the layoffs window (2025-01 to 2026-11). The posts come from startups and tech companies, the same population as Layoffs.fyi.

## Storage and Justification

Raw JSON is kept exactly as the API returned it, in document storage. The flattened tables go into PostgreSQL next to the layoffs and salary data.

| layer | where | contents |
|---|---|---|
| Raw | `raw/hn_hiring/*.json` + MongoDB `ai_jobs.hn_hiring_raw` | 23 thread files and 7,180 post documents, unmodified apart from 3 lineage fields (`_thread_month`, `_story_id`, `_fetched_at`) |
| Staging | PostgreSQL `staging.hn_*` | flattened CSVs loaded with every column as TEXT, no constraints |
| Clean | PostgreSQL `clean.hn_postings`, `clean.hn_posting_skills`, `clean.hn_rejected` | proper types, primary and foreign keys, NOT NULL and CHECK constraints |

- **Why MongoDB for raw:** each post is a nested JSON document whose fields vary from post to post, with replies nested inside. A document store keeps that shape without forcing a schema on load, so no source record is changed or dropped.
- **Why PostgreSQL for clean:** after flattening, the data has a fixed schema. Question 3 needs SQL joins to `clean.layoffs`, and constraints let the database itself reject bad values such as `salary_max < salary_min`.
- **Why a TEXT staging layer:** a bad value fails at a visible cast step, not silently during COPY. That is the same raw/clean split as our layoffs pipeline.
- **Reproducibility:** PostgreSQL 16 runs in Docker (`postgres:16`), and every step is a rerunnable script.

## Data Quality (full log: `quality/hn_quality_log.md`, 33 counters)

The main problem is that all the useful fields are buried in free text. 90.5% of posts follow the pipe-separated header convention, and the other 9.5% have to be parsed some other way.

- **Header format:** 6,386 pipe-separated (90.5%), 367 free-form prose (5.2%), 161 separated by dashes (2.3%), 142 with only one pipe (2.0%).
- **Missing fields:** salary is missing in 75.9% of posts, role in 21.8%, work mode in 10.3% and location in 8.8%. Another 206 posts say "Multiple roles" without naming any.
- **Misleading numbers:** in the first pass, 656 "salaries" were really funding or market figures ("$20M Series B", "$5T market"). We now skip any amount followed by M/B/T, million/billion or ARR. 32 implausible amounts and 5 ranges with min > max remain.
- **Mixed pay formats:** 200 non-USD salaries (105 EUR, 90 GBP, 5 CAD), 23 monthly and 37 hourly. Separators vary ("$150-200k", "$145~170k", "$120,000 to $160,000").
- **Inconsistent company names:** 1,410 names needed normalization: YC batch tags like "(YC S22)", legal suffixes, domains like "Modash.io", markdown links, and leading `#`/`**`. 4 headers start with a URL, 17 start with the role ("Senior React Engineer | Ping Data Intelligence | ..."), and 24 pack "Company - Role" into one field. 176 "names" are really sentences, 90 are anonymous ("Stealth", "Early-stage Startup"), and 86 are a role or location ("REMOTE", "Location: India").
- **Not job posts:** 72 meta comments to the thread, 25 job seekers posting in the hiring thread (including the "Location: / Remote: / Willing to relocate:" template), 6 positions marked filled or closed, 9 `[flagged]`/`[dead]`, 4 with no usable name, and 1 deleted.
- **Duplicates:** there are no duplicate post IDs. 7 posts repeat the same text within a month. 54 company-month groups have several separate posts, which is legitimate.
- **Keyword ambiguity:** "agent" also matches "real estate agents", and "AI" appears in company descriptions for non-AI jobs. This is why we separate *AI roles* from *AI-adjacent* posts.

## Initial Cleaning

Flattening and parsing happen in Python (`flatten_hn.py`), because the source is JSON with HTML text. Typing, constraints and reconciliation happen in SQL, in one transaction.

Row counts: **raw 7,180 → clean 7,056 + rejected 124.** The Python script and the SQL script each stop with an error if raw ≠ clean + rejected, if a thread's count differs from the manifest, or if a post ID repeats.

**In Python (flattening):**

- Converted the HTML to plain text (`<p>` becomes a line break, links keep their URL, entities decoded).
- Split the header line on pipes, then on dashes, then took free text before "is hiring". The method used is kept in `header_format`.
- Classified each header segment as role, location or employment type. When the header had no role, we took title-like lines from the body (903 posts; `role_source = 'body'`).
- Normalized company names into `company_name` and a join key, `company_key`. `company_raw` keeps the original. Sentence-like and generic names are flagged in `company_flag` and excluded from joins.
- Parsed salaries into min, max, currency and period. Monthly pay is annualized ×12 and hourly ×2,080. Currencies are not converted. Implausible values are set to NULL with `salary_flag` kept.
- Derived `work_mode` (remote, hybrid, onsite), `employment_type`, and visa flags.
- Classified posts as `ai_role` (AI term in the role title), `ai_adjacent` (AI term only elsewhere) or `non_ai`, and matched 49 skills into a bridge table.
- Rejected deleted, flagged, non-job, job-seeker, filled/closed and duplicate-text posts, keeping the first occurrence. Each one is stored with its reason.
- Imputed no missing values.

**In SQL (`hn_01_staging.sql`, `hn_02_clean.sql`):**

- Loaded the CSVs into TEXT staging tables with `\copy`, and checked the row counts against `hn_counts.csv`.
- Cast the types (`BIGINT`, `DATE`, `TIMESTAMPTZ`, `NUMERIC`, `BOOLEAN`) and converted empty strings to NULL.
- Added a primary key on `post_id`, a foreign key from skills to postings, a composite key on (post_id, skill), and CHECK constraints on categories, salary bounds (15k–1.5M per year), min ≤ max, and agreement between currency and salary.
- Checked that no post appears in both the clean and rejected tables.

**First results:** the share of posts mentioning AI rose from 46.7% (January 2025) to 65.5% (November 2026), while the share of AI roles stayed between 12.6% and 19.8%. The median stated USD pay is $187,500 for AI roles (n = 252) and $175,000 for non-AI roles (n = 639).

**Development note:** reviewing samples of the parsed output found several parser errors, which we fixed before the final run. Funding figures were being read as salaries (656 → 32 flagged). "Multiple roles" headers left roles empty (missing roles fell from 34% to 22%). "Agents" matched non-AI jobs. Requirement sentences were being taken as job titles. And company names in markdown links or brackets were being lost.
