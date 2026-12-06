# Final Video Script — Hacker News "Who is hiring?" segment

**About 4 minutes.** Part A (Scenes 1–5) is web pages only: open the links and read the narration. Part B shows the system running: one setup command before recording, one demo command during it.

## Scene 1 — The data source (~20 s)

**Show:** https://news.ycombinator.com/submitted?id=whoishiring → click one "Who is hiring?" thread and scroll past 2–3 job posts.

**Say:**

> Our semi-structured dataset is Hacker News' monthly "Who is hiring?" thread, where companies post one free-text comment per job. We collected 23 threads, from January 2025 to November 2026: 7,180 job posts.

## Scene 2 — Raw data (~25 s)

**Show:** https://hn.algolia.com/api/v1/items/50338728 (the November 2026 thread as raw JSON; tick "Pretty-print" in Chrome/Firefox if offered).

**Say:**

> The API returns one nested JSON document per thread: posts sit inside "children", with their replies nested inside them, and everything useful is buried in one HTML text field. We store it exactly as returned, in MongoDB, one document per post.

## Scene 3 — Cleaning and data quality (~45 s)

**Show:**

1. `quality/hn_quality_log.md` on GitHub — scroll the issue table.
2. `query_outputs.txt` on GitHub

**Say:**

> A Python script turns that text into columns. The quality log lists 33 kinds of problems. The biggest: salary is missing in 76 percent of posts, and funding like "we raised 50 million" looked like a salary, so we skip amounts in millions or billions. Company names came with extras like "YC S22" or ".com", and some posts weren't jobs at all, like people looking for work. We never guess missing values, and the numbers have to add up: 7,180 raw posts equal 7,056 clean plus 124 rejected.

## Scene 4 — Tables ready to serve (~25 s)

**Show:** `serving_outputs.txt` on GitHub — **S1** and **S3**; then open `exports/hn_company_postings.csv` on GitHub

**Say:**

> Our layoffs question is about companies, so the serving step builds a table of 2,964 companies from 6,704 usable posts. One SQL function normalizes names, so "Monday.com" or "HubSpot, Inc." matches the same company in the layoffs data.

## Scene 5 — Answering Question 1 (~30 s)

**Show:** `charts/q1_skills_by_role_heatmap.png`, then `charts/q1_ai_role_skill_change.png` (both on GitHub).

**Say:**

> The serving tables also answer Question 1. Every role has its own skill signature: data engineers stand out on Airflow and dbt, DevOps on Terraform and Kubernetes, and ML engineers on PyTorch and RAG. And in AI roles, mentions of AI agents rose from 21 to 31 percent of posts in one year.

*(The layoffs-join segment continues from here.)*

## Part B — The system running (you can record this in a separate take if it's easier)

**Before recording:** open Docker Desktop, then in Terminal:

```
git clone https://github.com/nivider777/95815_AI_Job_market_HackerNews.git
cd 95815_AI_Job_market_HackerNews
bash setup_for_video.sh
```

It starts the two databases in Docker, loads the raw posts and runs the whole pipeline. It should end with **ALL OK**.

**B1. Containers (~15 s).** Show: Docker Desktop → Containers, with `hn-postgres` and `hn-mongo` running.

> Both databases run in Docker: PostgreSQL 16 for the tables and MongoDB 7 for the raw documents.

**B2–B5. Run the demo:** in the same Terminal, run `bash video_demo.sh`. It runs the pipeline, then shows one stage at a time and waits for **Enter** before the next, so read each line below, then press Enter.

> **(Pipeline)** The pipeline runs end to end, and each step checks its own counts: 7,180 raw posts become 7,056 clean plus 124 rejected, and 6,704 posts are served.

> **(Raw — MongoDB)** The raw layer: 7,180 documents, exactly as the API returned them.

> **(Staging)** Staging stores every column as text, so nothing is rejected on load.

> **(Clean)** The clean table has real types and constraints. Here are a few cleaned posts, and every rejected post is kept with its reason.

> **(Serving)** And these are the tables the analysis reads: companies for the layoffs join, and skill shares by role.
