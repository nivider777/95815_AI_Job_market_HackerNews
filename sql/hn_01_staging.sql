-- hn_01_staging.sql
-- Load the flattened HN CSVs into PostgreSQL exactly as written: every column TEXT,
-- no constraints, so nothing is altered or rejected on load.
-- Raw layer for this dataset = untouched API JSON in raw/hn_hiring/ (and MongoDB).
--
-- Run from the project folder:
--   psql -d <your_db> -v ON_ERROR_STOP=1 -f sql/hn_01_staging.sql

CREATE SCHEMA IF NOT EXISTS staging;

DROP TABLE IF EXISTS staging.hn_postings, staging.hn_posting_skills,
                     staging.hn_rejected, staging.hn_counts;

CREATE TABLE staging.hn_postings (
    post_id TEXT, thread_month TEXT, story_id TEXT, author TEXT, posted_at TEXT,
    company_raw TEXT, company_name TEXT, company_key TEXT, company_flag TEXT,
    role_title TEXT, role_source TEXT, location_raw TEXT, work_mode TEXT,
    employment_type TEXT, mentions_visa TEXT, no_visa_stated TEXT,
    salary_min TEXT, salary_max TEXT, salary_currency TEXT, salary_period TEXT,
    salary_annual_min TEXT, salary_annual_max TEXT, salary_flag TEXT,
    is_ai_role TEXT, ai_mentioned TEXT, ai_category TEXT, header_format TEXT,
    n_replies TEXT, text_length TEXT, description TEXT, company_month_posts TEXT
);
CREATE TABLE staging.hn_posting_skills (post_id TEXT, skill TEXT, skill_category TEXT);
CREATE TABLE staging.hn_rejected (post_id TEXT, thread_month TEXT, story_id TEXT,
                                  reason TEXT, detail TEXT, raw_text TEXT);
CREATE TABLE staging.hn_counts (raw_posts TEXT, accepted TEXT, rejected TEXT, skill_rows TEXT);

\copy staging.hn_postings       FROM 'staging/hn_postings.csv'       WITH (FORMAT csv, HEADER true)
\copy staging.hn_posting_skills FROM 'staging/hn_posting_skills.csv' WITH (FORMAT csv, HEADER true)
\copy staging.hn_rejected       FROM 'staging/hn_rejected.csv'       WITH (FORMAT csv, HEADER true)
\copy staging.hn_counts         FROM 'staging/hn_counts.csv'         WITH (FORMAT csv, HEADER true)

-- Fail if the load lost or gained rows versus what flatten_hn.py wrote.
DO $$
DECLARE c RECORD;
BEGIN
    SELECT * INTO c FROM staging.hn_counts;
    IF (SELECT count(*) FROM staging.hn_postings) <> c.accepted::int THEN
        RAISE EXCEPTION 'hn_postings: loaded % rows, expected %',
            (SELECT count(*) FROM staging.hn_postings), c.accepted;
    END IF;
    IF (SELECT count(*) FROM staging.hn_posting_skills) <> c.skill_rows::int THEN
        RAISE EXCEPTION 'hn_posting_skills row count mismatch';
    END IF;
    IF (SELECT count(*) FROM staging.hn_rejected) <> c.rejected::int THEN
        RAISE EXCEPTION 'hn_rejected row count mismatch';
    END IF;
    RAISE NOTICE 'staging load OK: % postings, % skills, % rejected (raw %)',
        c.accepted, c.skill_rows, c.rejected, c.raw_posts;
END $$;
