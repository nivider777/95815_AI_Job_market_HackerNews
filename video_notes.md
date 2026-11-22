# Video Notes — Hacker News "Who is hiring?" segment (about 1 minute of the 5-minute video)

## Pages to show

- Thread list (source website): https://news.ycombinator.com/submitted?id=whoishiring
- One thread, e.g. November 2026: https://news.ycombinator.com/item?id=50338728
- API used for ingestion: https://hn.algolia.com/api

## Narration script (about 45 seconds)

Our semi-structured dataset is the monthly Hacker News "Who is hiring?" thread, where companies post one free-text
comment per job post. We pulled all 23 threads from January 2025 to November 2026 through the public Algolia HN
API: 7,180 job posts, stored as nested JSON exactly as the API returned them, one document per post in MongoDB. All
the useful information is inside an HTML text field. About 90 percent of posts follow an informal
"Company | Location | Role" header, and the rest are free prose or use dashes. So the hard part was parsing: our Python
flattener turns each post into a row with company, role, location, remote or onsite, salary and an AI flag, plus a
bridge table of 48 skills. The worst quality issues were funding figures like "raised $20M" being read as salaries,
company names wrapped in YC tags, links and markdown, and posts that were not jobs at all, such as job seekers or
closed positions. We loaded the flattened CSVs into a text-only staging schema, then built typed tables with keys
and CHECK constraints in one transaction. Nothing is imputed, and 7,076 clean posts plus 104 rejected posts add back
up to exactly 7,180.

## What to show on screen (in order)

1. **HN thread page:** the "Ask HN: Who is hiring? (November 2026)" thread and two or three posts, so the free-text
   header format is visible.
2. **`ingest_hn_hiring.py`:** the two API calls (`search_by_date` for the thread list, `items/<id>` for a whole thread)
   and the count check before the MongoDB load.
3. **Raw JSON:** open `raw/hn_hiring/2026-11_50338728.json` in VS Code and fold it to show the nesting:
   story → `children` (posts) → `children` (replies), with `text` as HTML.
4. **MongoDB Compass:** `ai_jobs.hn_hiring_raw`, one document per post (skip this step if you did not load MongoDB).
5. **`flatten_hn.py`:** scroll to `split_header`, `clean_company`, `parse_salary` and `SKILLS`.
6. **`quality/hn_quality_log.md`:** the reconciliation line (raw 7,180 = accepted 7,076 + rejected 104) and the
   issue table.
7. **`sql/hn_01_staging.sql`:** every column TEXT, the `\copy` lines, and the row-count check; its output is
   "staging load OK: 7076 postings, 17266 skills, 104 rejected (raw 7180)".
8. **`sql/hn_02_clean.sql`:** the types, primary and foreign keys, CHECK constraints, and the reconciliation
   `DO` block; its output is "clean OK: raw 7180 = clean 7076 + rejected 104".
9. **`query_outputs.txt`:** screenshot these sections:
   - V1: final counts;
   - E1: free-text header → columns;
   - E3: company normalization (YC tags, domains);
   - E5: salary text → annual numbers (CAD, EUR);
   - E6: funding figures not read as salary;
   - E8: role taken from the body;
   - E9: rejected posts by reason;
   - Q1: AI share by month (46.7% → 66.1%).
10. **Clean data in psql or pgAdmin:** run `\d clean.hn_postings` to show the types, keys and constraints.

Command to regenerate the outputs:

```
docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -f sql/hn_03_verify_and_examples.sql > query_outputs.txt
```

## Key numbers (all from executed scripts)

| Metric | Value |
|---|---|
| Threads / months | 23 / 2025-01 to 2026-11 |
| Raw top-level posts | 7,180 (223–410 per month), plus 2,273 nested replies not flattened |
| Raw size | 13 MB JSON |
| Clean posts / rejected posts | 7,076 / 104 (raw = clean + rejected ✔) |
| Rejected by reason | not a job post 72, flagged/dead 9, duplicate text 7, job seeker 6, filled/closed 6, no company 3, deleted 1 |
| Skill rows / distinct skills | 17,266 / 48 |
| Header format | pipe 6,386 (90.2%), free-form 386, dash 162, one pipe 142 |
| Company names normalized | 1,373 (223 YC tags removed); 197 sentence-like and 59 generic flagged |
| Distinct companies (usable for joins) | 3,040 |
| Role missing | 1,570 (22.2%); 907 more recovered from the post body |
| Salary parsed | 1,662 (23.5%); 200 non-USD, 23 monthly, 37 hourly annualized |
| Salary rejected as implausible / min > max | 32 / 5 (set to NULL, flag kept) |
| Location / work mode missing | 652 (9.2%) / 726 (10.3%) |
| AI role / AI-adjacent / non-AI | 1,116 (15.8%) / 2,907 (41.1%) / 3,053 (43.1%) |
| Posts mentioning AI, first vs last month | 46.7% (2025-01) → 66.1% (2026-11) |
| AI-role share range by month | 12.6% – 19.2% |
| Median stated USD pay (annual midpoint) | $187,500 AI role (n = 251) vs $175,000 non-AI (n = 639) |
| Remote share | 54.1% AI role vs 62.1% non-AI |
