-- load_hn_serving_from_csv.sql
-- For teammates: load Derek's HN serving tables into YOUR database from the CSVs in exports/,
-- without running the HN pipeline. Creates public.company_key(), serve.hn_company_postings
-- and serve.hn_company_summary. Rerunnable. Run from the repository root:
--
--   docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/load_hn_serving_from_csv.sql
--
-- Then run sql/hn_04_layoffs_join.sql.

BEGIN;

CREATE OR REPLACE FUNCTION public.company_key(name text)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE
RETURN NULLIF(
  regexp_replace(
    regexp_replace(
      regexp_replace(
        regexp_replace(regexp_replace(lower(btrim(name)), '\(.*?\)|\[.*?\]', '', 'g'), '\s*[\[(,].*$', ''),
        '[,\s]+(inc|llc|ltd|gmbh|corp|corporation|co|bv|sa|ag|plc)\.?\s*$', ''),
      '\.(com|ai|io|co|dev|app|xyz|org|net|tech|so|sh)\s*$', ''),
    '[^a-z0-9]', '', 'g'),
  '');

CREATE SCHEMA IF NOT EXISTS serve;
DROP TABLE IF EXISTS serve.hn_company_summary, serve.hn_company_postings;

CREATE TABLE serve.hn_company_postings (
    post_id      BIGINT PRIMARY KEY,
    company_name TEXT NOT NULL,
    company_key  TEXT NOT NULL CHECK (company_key ~ '^[a-z0-9]+$'),
    key_is_short BOOLEAN NOT NULL,
    posted_at    TIMESTAMPTZ NOT NULL,
    posted_date  DATE NOT NULL,
    thread_month DATE NOT NULL,
    role_title   TEXT,
    ai_category  TEXT NOT NULL CHECK (ai_category IN ('ai_role', 'ai_adjacent', 'non_ai')),
    is_ai_role   BOOLEAN NOT NULL,
    ai_mentioned BOOLEAN NOT NULL,
    work_mode    TEXT,
    location_raw TEXT,
    hn_url       TEXT NOT NULL
);
\copy serve.hn_company_postings FROM 'exports/hn_company_postings.csv' WITH (FORMAT csv, HEADER true)
CREATE INDEX ON serve.hn_company_postings (company_key, posted_date);

CREATE TABLE serve.hn_company_summary (
    company_key        TEXT PRIMARY KEY,
    company_name       TEXT NOT NULL,
    name_variants      INTEGER NOT NULL,
    key_is_short       BOOLEAN NOT NULL,
    n_posts            INTEGER NOT NULL,
    n_ai_role_posts    INTEGER NOT NULL,
    n_ai_mentioned     INTEGER NOT NULL,
    months_active      INTEGER NOT NULL,
    first_posted       DATE NOT NULL,
    last_posted        DATE NOT NULL,
    first_ai_role_post DATE,
    last_ai_role_post  DATE
);
\copy serve.hn_company_summary FROM 'exports/hn_company_summary.csv' WITH (FORMAT csv, HEADER true)

DO $$
BEGIN
    IF (SELECT count(*) FROM serve.hn_company_postings) <> 6704 THEN
        RAISE EXCEPTION 'hn_company_postings: expected 6704 rows, got %', (SELECT count(*) FROM serve.hn_company_postings);
    END IF;
    IF (SELECT count(*) FROM serve.hn_company_summary) <> 2964 THEN
        RAISE EXCEPTION 'hn_company_summary: expected 2964 rows, got %', (SELECT count(*) FROM serve.hn_company_summary);
    END IF;
    IF EXISTS (SELECT 1 FROM serve.hn_company_postings p
               LEFT JOIN serve.hn_company_summary s USING (company_key) WHERE s.company_key IS NULL) THEN
        RAISE EXCEPTION 'a posting has no matching company in the summary';
    END IF;
    IF EXISTS (SELECT 1 FROM serve.hn_company_postings
               WHERE public.company_key(company_name) IS DISTINCT FROM company_key) THEN
        RAISE EXCEPTION 'company_key() in this database does not reproduce the exported keys';
    END IF;
    RAISE NOTICE 'HN serving tables loaded: 6704 postings, 2964 companies';
END $$;

COMMIT;
