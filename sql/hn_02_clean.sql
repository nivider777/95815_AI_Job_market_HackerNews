-- hn_02_clean.sql
-- Typed, constrained, analysis-ready HN tables. Runs in one transaction:
-- any failed cast, constraint, or reconciliation check rolls everything back.
--
--   psql -d <your_db> -v ON_ERROR_STOP=1 -f sql/hn_02_clean.sql

BEGIN;

CREATE SCHEMA IF NOT EXISTS clean;
DROP TABLE IF EXISTS clean.hn_posting_skills, clean.hn_postings, clean.hn_rejected;

CREATE TABLE clean.hn_postings (
    post_id             BIGINT PRIMARY KEY,
    thread_month        DATE        NOT NULL,          -- first day of the thread month
    story_id            BIGINT      NOT NULL,
    author              TEXT        NOT NULL,
    posted_at           TIMESTAMPTZ NOT NULL,
    company_raw         TEXT        NOT NULL,
    company_name        TEXT        NOT NULL,
    company_key         TEXT        NOT NULL CHECK (company_key ~ '^[a-z0-9]+$'),
    company_flag        TEXT CHECK (company_flag IN ('sentence_not_name', 'generic_or_anonymous',
                                                 'role_or_location_not_name')),
    role_title          TEXT,
    role_source         TEXT CHECK (role_source IN ('header', 'body', 'multiple_unspecified')),
    location_raw        TEXT,
    work_mode           TEXT CHECK (work_mode IN ('remote', 'hybrid', 'onsite')),
    employment_type     TEXT CHECK (employment_type IN ('full_time', 'part_time', 'contract', 'intern')),
    mentions_visa       BOOLEAN NOT NULL,
    no_visa_stated      BOOLEAN NOT NULL,
    salary_min          NUMERIC(12,2) CHECK (salary_min > 0),
    salary_max          NUMERIC(12,2),
    salary_currency     TEXT CHECK (salary_currency IN ('USD', 'EUR', 'GBP', 'CAD')),
    salary_period       TEXT CHECK (salary_period IN ('year', 'month', 'hour')),
    salary_annual_min   INTEGER,
    salary_annual_max   INTEGER,
    salary_flag         TEXT,
    is_ai_role          BOOLEAN NOT NULL,
    ai_mentioned        BOOLEAN NOT NULL,
    ai_category         TEXT NOT NULL CHECK (ai_category IN ('ai_role', 'ai_adjacent', 'non_ai')),
    header_format       TEXT NOT NULL,
    n_replies           INTEGER NOT NULL CHECK (n_replies >= 0),
    text_length         INTEGER NOT NULL CHECK (text_length > 0),
    company_month_posts INTEGER NOT NULL CHECK (company_month_posts >= 1),
    description         TEXT NOT NULL,
    CHECK (salary_min IS NULL OR salary_max >= salary_min),
    CHECK (salary_annual_min IS NULL OR salary_annual_min BETWEEN 15000 AND 1500000),
    CHECK ((salary_min IS NULL) = (salary_currency IS NULL)),
    CHECK (NOT is_ai_role OR ai_category = 'ai_role')
);

INSERT INTO clean.hn_postings
SELECT post_id::bigint,
       to_date(thread_month || '-01', 'YYYY-MM-DD'),
       story_id::bigint,
       author,
       posted_at::timestamptz,
       company_raw, company_name, company_key,
       NULLIF(company_flag, ''),
       NULLIF(role_title, ''), NULLIF(role_source, ''), NULLIF(location_raw, ''),
       NULLIF(work_mode, ''), NULLIF(employment_type, ''),
       mentions_visa::boolean, no_visa_stated::boolean,
       NULLIF(salary_min, '')::numeric, NULLIF(salary_max, '')::numeric,
       NULLIF(salary_currency, ''), NULLIF(salary_period, ''),
       NULLIF(salary_annual_min, '')::int, NULLIF(salary_annual_max, '')::int,
       NULLIF(salary_flag, ''),
       is_ai_role::boolean, ai_mentioned::boolean, ai_category, header_format,
       n_replies::int, text_length::int, company_month_posts::int,
       description
FROM staging.hn_postings;

CREATE INDEX ON clean.hn_postings (company_key);
CREATE INDEX ON clean.hn_postings (thread_month);

CREATE TABLE clean.hn_posting_skills (
    post_id        BIGINT NOT NULL REFERENCES clean.hn_postings (post_id),
    skill          TEXT   NOT NULL,
    skill_category TEXT   NOT NULL CHECK (skill_category IN
                          ('language', 'ai_ml', 'data', 'cloud_infra', 'web')),
    PRIMARY KEY (post_id, skill)
);
INSERT INTO clean.hn_posting_skills
SELECT post_id::bigint, skill, skill_category FROM staging.hn_posting_skills;

CREATE TABLE clean.hn_rejected (
    post_id      BIGINT PRIMARY KEY,
    thread_month DATE NOT NULL,
    story_id     BIGINT NOT NULL,
    reason       TEXT NOT NULL,
    detail       TEXT,
    raw_text     TEXT
);
INSERT INTO clean.hn_rejected
SELECT post_id::bigint, to_date(thread_month || '-01', 'YYYY-MM-DD'), story_id::bigint,
       reason, NULLIF(detail, ''), NULLIF(raw_text, '')
FROM staging.hn_rejected;

-- Reconciliation: raw posts = clean + rejected, and no post in both.
DO $$
DECLARE raw_n int; clean_n int; rej_n int;
BEGIN
    SELECT raw_posts::int INTO raw_n FROM staging.hn_counts;
    SELECT count(*) INTO clean_n FROM clean.hn_postings;
    SELECT count(*) INTO rej_n   FROM clean.hn_rejected;
    IF raw_n <> clean_n + rej_n THEN
        RAISE EXCEPTION 'raw % <> clean % + rejected %', raw_n, clean_n, rej_n;
    END IF;
    IF EXISTS (SELECT 1 FROM clean.hn_postings p JOIN clean.hn_rejected r USING (post_id)) THEN
        RAISE EXCEPTION 'a post is in both clean and rejected';
    END IF;
    RAISE NOTICE 'clean OK: raw % = clean % + rejected %', raw_n, clean_n, rej_n;
END $$;

COMMIT;
