# Final Video Script — Hacker News "Who is hiring?" segment

**About 5-6 minutes.** Part A (Scenes 1–5) is web pages only: open the links and read the narration. Part B shows the system running. one setup command before recording, one demo command during it.

## Scene 1 — The data source (~30 s)

**Show:** https://news.ycombinator.com/submitted?id=whoishiring → click one "Who is hiring?" thread and scroll past 2–3 job posts.

**Say:**

> Our semi-structured dataset is Hacker News' monthly "Who is hiring?" thread. Every month, companies reply with one free-text comment per job. We collected every thread from January 2025 to November 2026: 23 threads and 7,180 job posts. We use them to answer which skills AI job posts ask for and how they differ by role, and to supply the hiring side of our layoffs question.

## Scene 2 — Raw data (~40 s)

**Show:** https://hn.algolia.com/api/v1/items/50338728 (the November 2026 thread as raw JSON; tick "Pretty-print" in Chrome/Firefox if offered).

**Say:**

> This is what the API returns: one nested JSON document per thread. Each post sits inside "children", and its replies are nested inside it again. Everything useful — company, role, location, salary — is buried in one HTML text field, and every company formats it differently. A Python script downloads all 23 threads, and we keep them exactly as returned, as files and in MongoDB, one document per post: 7,180 documents, matching the source.

## Scene 3 — Cleaning and data quality (~60 s)

**Show:**

1. `quality/hn_quality_log.md` on GitHub — scroll the issue table.
2. `query_outputs.txt` on GitHub

**Say:**

> A second Python script turns that text into columns using fixed rules — regular expressions, no AI model — so it gives the same result every time. About 90 percent of posts start with a "Company | Location | Role" line; the rest are free prose, so the parser has fallbacks. The quality log lists 33 kinds of problems. Salary is missing in 76 percent of posts. Funding amounts like "raised 50 million dollars" looked like salaries, so we skip numbers followed by M or B — here, the real salary range is kept and the funding figure ignored. Company names came with extras like "YC S22" or ".com", so we normalize them. Some posts weren't jobs at all: job seekers, filled positions, flagged comments. We never guess missing values. The cleaned data goes into PostgreSQL with types, keys and constraints, and the script stops unless the numbers add up: 7,180 raw posts equal 7,056 clean plus 124 rejected, each kept with its reason.

## Scene 4 — Tables ready to serve (~40 s)

**Show:** `serving_outputs.txt` on GitHub — **S1** and **S3**; then open `exports/hn_company_postings.csv` on GitHub

**Say:**

> The clean table has one row per job post, but our layoffs question is about companies. So the serving step builds a table of 6,704 usable posts and one of 2,964 companies, with posting dates and whether each post is an AI role. Matching company names across datasets is the tricky part: one SQL function turns "Monday.com" and "HubSpot, Inc." into "monday" and "hubspot", so the same company matches in both datasets. Posts whose "company" was really a job title, a location or "Stealth" are left out of the join.

## Scene 5 — Answering Question 1 (~60 s)

**Show:** `charts/q1_skills_by_role_heatmap.png`, then `charts/q1_ai_role_skill_change.png` (both on GitHub).

**Say:**

> For Question 1, we grouped posts into role families from their job titles and measured how often each skill is named. The heatmap shows that every role has its own signature. Python is common almost everywhere, but data engineers stand out on Airflow and dbt, mobile developers on Swift and React Native, DevOps on Terraform and Kubernetes, and machine-learning engineers on fine-tuning, PyTorch and RAG.

> The second chart compares 2025 with 2026 for AI roles. Mentions of AI agents rose from 21 to 31 percent, and RAG from 4 to 10 percent — both statistically significant — while general "LLM" mentions stayed flat at about 30 percent. So simply knowing LLMs no longer stands out; the demand is growing for people who build agents and retrieval systems.

> These HN tables now feed into the layoffs join.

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

> **(Pipeline)** First the Python flattener runs: 7,180 raw posts become 7,056 accepted and 124 rejected. Then the SQL scripts run end to end, and each checks its own counts: staging loads 7,056 posts, clean reconciles 7,180 with 7,056 plus 124, serving builds 6,704 posts, and the skills analysis covers all 7,056.

> **(Raw — MongoDB)** This is the raw layer: 7,180 posts, one document each, exactly as the API returned them, with the HTML text and replies still nested inside.

> **(Staging)** Staging holds the flattened posts with every column stored as text, so nothing is rejected on load.

> **(Clean)** The clean table has real types — numbers, dates, true or false — a primary key and CHECK constraints. Here are a few cleaned posts, with the salary turned into an annual number and each post labelled AI role or not. Raw equals clean plus rejected, and every rejected post is kept with its reason.

> **(Serving)** These are the tables the analysis reads: one row per company for the layoffs join, and for Question 1, the share of each role's posts that name each skill.
