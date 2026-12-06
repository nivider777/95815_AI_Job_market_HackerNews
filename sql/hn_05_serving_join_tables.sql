-- hn_05_serving_join_tables.sql
-- Serving tables for the HN <-> Layoffs integration (Question 3), plus the shared
-- company_key() function both sides must use. Runs in one transaction; rerunnable.
--
--   docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/hn_05_serving_join_tables.sql
--
-- Inputs : clean.hn_postings (hn_02_clean.sql)
-- Outputs: public.company_key(text)        normalization used for every company join
--          serve.hn_company_postings       one row per usable job post
--          serve.hn_company_summary        one row per company

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Shared normalization. Mirrors clean_company() in flatten_hn.py, in the same
--    order, so a layoffs name and an HN name for the same firm give the same key:
--      "Monday.com" -> monday    "HubSpot, Inc." -> hubspot    "Kombo (YC S22)" -> kombo
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.company_key(name text)
RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE
RETURN NULLIF(
  regexp_replace(                                                   -- 5. letters and digits only
    regexp_replace(                                                 -- 4. trailing domain (.com, .ai, ...)
      regexp_replace(                                               -- 3. legal suffix (Inc, LLC, GmbH, ...)
        regexp_replace(                                             -- 2b. unclosed "[" "(" or ", anything" -> cut
          regexp_replace(                                           -- 2. (YC S22), (anything), [anything]
            lower(btrim(name)),                                     -- 1. lowercase, trim
            '\(.*?\)|\[.*?\]', '', 'g'),
          '\s*[\[(,].*$', ''),
        '[,\s]+(inc|llc|ltd|gmbh|corp|corporation|co|bv|sa|ag|plc)\.?\s*$', ''),
      '\.(com|ai|io|co|dev|app|xyz|org|net|tech|so|sh)\s*$', ''),
    '[^a-z0-9]', '', 'g'),
  '');

COMMENT ON FUNCTION public.company_key(text) IS
  'Company join key shared by HN, Layoffs and any other source. Mirrors flatten_hn.clean_company().';

CREATE SCHEMA IF NOT EXISTS serve;
DROP TABLE IF EXISTS serve.hn_company_summary, serve.hn_company_postings;

-- ---------------------------------------------------------------------------
-- 2. Post-level table: the input Yu-Hsuan / James join to clean.layoffs.
--    Excludes posts whose "company" is a sentence or anonymous (company_flag),
--    because those cannot be matched to a real employer.
-- ---------------------------------------------------------------------------
CREATE TABLE serve.hn_company_postings (
    post_id          BIGINT PRIMARY KEY REFERENCES clean.hn_postings (post_id),
    company_name     TEXT        NOT NULL,
    company_key      TEXT        NOT NULL CHECK (company_key ~ '^[a-z0-9]+$'),
    key_is_short     BOOLEAN     NOT NULL,   -- <= 4 characters: review matches by hand
    posted_at        TIMESTAMPTZ NOT NULL,
    posted_date      DATE        NOT NULL,   -- compare with layoffs.date
    thread_month     DATE        NOT NULL,
    role_title       TEXT,
    ai_category      TEXT        NOT NULL CHECK (ai_category IN ('ai_role', 'ai_adjacent', 'non_ai')),
    is_ai_role       BOOLEAN     NOT NULL,
    ai_mentioned     BOOLEAN     NOT NULL,
    work_mode        TEXT,
    location_raw     TEXT,
    hn_url           TEXT        NOT NULL    -- open the original post to verify a match
);

INSERT INTO serve.hn_company_postings
SELECT post_id,
       company_name,
       company_key,
       length(company_key) <= 4,
       posted_at,
       (posted_at AT TIME ZONE 'UTC')::date,
       thread_month,
       -- contact emails sometimes sit in the header; drop them so the exported table holds none
       NULLIF(btrim(regexp_replace(role_title,   '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '', 'g'), ' /,-'), ''),
       ai_category,
       is_ai_role,
       ai_mentioned,
       work_mode,
       NULLIF(btrim(regexp_replace(location_raw, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '', 'g'), ' /,-'), ''),
       'https://news.ycombinator.com/item?id=' || post_id
FROM clean.hn_postings
WHERE company_flag IS NULL;

CREATE INDEX ON serve.hn_company_postings (company_key, posted_date);

-- ---------------------------------------------------------------------------
-- 3. Company-level table: one row per company_key.
-- ---------------------------------------------------------------------------
CREATE TABLE serve.hn_company_summary (
    company_key         TEXT PRIMARY KEY,
    company_name        TEXT    NOT NULL,   -- most frequent spelling
    name_variants       INTEGER NOT NULL CHECK (name_variants >= 1),
    key_is_short        BOOLEAN NOT NULL,
    n_posts             INTEGER NOT NULL CHECK (n_posts >= 1),
    n_ai_role_posts     INTEGER NOT NULL CHECK (n_ai_role_posts BETWEEN 0 AND n_posts),
    n_ai_mentioned      INTEGER NOT NULL CHECK (n_ai_mentioned BETWEEN 0 AND n_posts),
    months_active       INTEGER NOT NULL CHECK (months_active BETWEEN 1 AND 23),
    first_posted        DATE    NOT NULL,
    last_posted         DATE    NOT NULL,
    first_ai_role_post  DATE,
    last_ai_role_post   DATE,
    CHECK (first_posted <= last_posted)
);

INSERT INTO serve.hn_company_summary
SELECT company_key,
       mode() WITHIN GROUP (ORDER BY company_name),
       count(DISTINCT company_name),
       bool_or(key_is_short),
       count(*),
       count(*) FILTER (WHERE is_ai_role),
       count(*) FILTER (WHERE ai_mentioned),
       count(DISTINCT thread_month),
       min(posted_date),
       max(posted_date),
       min(posted_date) FILTER (WHERE is_ai_role),
       max(posted_date) FILTER (WHERE is_ai_role)
FROM serve.hn_company_postings
GROUP BY company_key;

-- ---------------------------------------------------------------------------
-- 4. Checks (fail loudly).
-- ---------------------------------------------------------------------------
DO $$
DECLARE n_clean int; n_flag int; n_post int; n_sum int; n_mismatch int;
BEGIN
    SELECT count(*) INTO n_clean FROM clean.hn_postings;
    SELECT count(*) INTO n_flag  FROM clean.hn_postings WHERE company_flag IS NOT NULL;
    SELECT count(*) INTO n_post  FROM serve.hn_company_postings;
    SELECT sum(n_posts) INTO n_sum FROM serve.hn_company_summary;
    IF n_post <> n_clean - n_flag THEN
        RAISE EXCEPTION 'postings %, expected clean % - flagged %', n_post, n_clean, n_flag;
    END IF;
    IF n_sum <> n_post THEN
        RAISE EXCEPTION 'summary covers % posts, postings table has %', n_sum, n_post;
    END IF;
    -- the SQL function must reproduce the key Python built
    SELECT count(*) INTO n_mismatch FROM serve.hn_company_postings
    WHERE public.company_key(company_name) IS DISTINCT FROM company_key;
    IF n_mismatch > 0 THEN
        RAISE EXCEPTION '% posts where company_key(company_name) differs from the Python key', n_mismatch;
    END IF;
    RAISE NOTICE 'serving OK: % postings (% flagged names excluded), % companies, key function agrees on all rows',
        n_post, n_flag, (SELECT count(*) FROM serve.hn_company_summary);
END $$;

COMMIT;
