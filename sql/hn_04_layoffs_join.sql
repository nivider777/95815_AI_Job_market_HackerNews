-- hn_04_layoffs_join.sql
-- Question 3: among companies with 2025-2026 layoffs, which posted on HN after their last layoff,
-- did they post AI roles, and how does that differ by industry and funding stage? Read-only.
--
-- Needs, in the SAME database:
--   serve.layoff_companies_2025_26   (Layoffs repo, sql/05_serve.sql: one row per company,
--                                     company_key, company, industry, stage_group, last_layoff_date ...)
--   serve.hn_company_postings        (this repo: sql/hn_05_serving_join_tables.sql,
--   serve.hn_company_summary          or sql/load_hn_serving_from_csv.sql)
--   public.company_key(text)          (created by either of those two scripts)
--
-- Matching rule. The two repos build company_key differently:
--   Layoffs : lower-case letters and digits only        "Monday.com" -> mondaycom
--   HN      : public.company_key() also drops domains,  "Monday.com" -> monday
--             legal suffixes and parentheticals
-- A layoff company matches an HN company when EITHER the layoffs key equals the HN key, OR the
-- layoff company name run through public.company_key() equals the HN key. Both are exact matches
-- on normalized names; nothing is fuzzy. Short keys (<= 4 characters) are listed for manual review.
--
--   docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -f sql/hn_04_layoffs_join.sql > join_outputs.txt

\pset footer off
\pset null '-'

DROP TABLE IF EXISTS pg_temp.q3_match;
CREATE TEMP TABLE q3_match AS
SELECT DISTINCT ON (l.company_key)
       l.company_key            AS layoff_key,
       l.company                AS layoffs_name,
       l.industry, l.stage_group, l.last_layoff_date, l.shut_down,
       s.company_key            AS hn_key,
       s.company_name           AS hn_name,
       s.key_is_short,
       CASE WHEN s.company_key = l.company_key THEN 'same key' ELSE 'via company_key()' END AS matched_by
FROM serve.layoff_companies_2025_26 l
JOIN serve.hn_company_summary s
  ON s.company_key = l.company_key
  OR s.company_key = public.company_key(l.company)
ORDER BY l.company_key, (s.company_key = l.company_key) DESC;

\echo '=== J1: match coverage ==='
SELECT (SELECT count(*) FROM serve.layoff_companies_2025_26)          AS layoff_companies_2025_26,
       count(*)                                                       AS also_posted_on_hn,
       count(*) FILTER (WHERE matched_by = 'via company_key()')       AS matched_only_via_hn_rule,
       count(*) FILTER (WHERE key_is_short)                           AS short_keys_to_review
FROM q3_match;

\echo '=== J2: match review list (check the names agree; open hn_url for short keys) ==='
SELECT m.layoffs_name, m.hn_name, m.matched_by, m.key_is_short, m.last_layoff_date,
       (SELECT hn_url FROM serve.hn_company_postings p
         WHERE p.company_key = m.hn_key ORDER BY posted_date DESC LIMIT 1) AS latest_hn_post
FROM q3_match m
ORDER BY m.key_is_short DESC, m.layoffs_name;

\echo '=== J3: HN posts after each company''s last 2025-2026 layoff ==='
SELECT m.layoffs_name, m.industry, m.stage_group, m.last_layoff_date,
       count(p.*)                             AS hn_posts_after,
       count(p.*) FILTER (WHERE p.is_ai_role) AS ai_role_posts_after,
       min(p.posted_date)                     AS first_post_after
FROM q3_match m
LEFT JOIN serve.hn_company_postings p
  ON p.company_key = m.hn_key AND p.posted_date > m.last_layoff_date
GROUP BY 1, 2, 3, 4
ORDER BY hn_posts_after DESC, m.layoffs_name;

\echo '=== J4: by industry - layoff companies still hiring on HN after the layoff ==='
WITH per_company AS (
    SELECT l.company_key, l.industry,
           bool_or(p.post_id IS NOT NULL)        AS posted_after,
           bool_or(coalesce(p.is_ai_role, false)) AS ai_role_after
    FROM serve.layoff_companies_2025_26 l
    LEFT JOIN q3_match m ON m.layoff_key = l.company_key
    LEFT JOIN serve.hn_company_postings p
           ON p.company_key = m.hn_key AND p.posted_date > l.last_layoff_date
    GROUP BY 1, 2)
SELECT coalesce(industry, '(none)') AS industry, count(*) AS layoff_companies,
       count(*) FILTER (WHERE posted_after)  AS posted_on_hn_after,
       count(*) FILTER (WHERE ai_role_after) AS posted_ai_role_after,
       round(100.0 * count(*) FILTER (WHERE ai_role_after) / count(*), 1) AS pct_ai_role_after
FROM per_company GROUP BY 1 ORDER BY posted_on_hn_after DESC, layoff_companies DESC;

\echo '=== J5: by funding stage group ==='
WITH per_company AS (
    SELECT l.company_key, l.stage_group,
           bool_or(p.post_id IS NOT NULL)        AS posted_after,
           bool_or(coalesce(p.is_ai_role, false)) AS ai_role_after
    FROM serve.layoff_companies_2025_26 l
    LEFT JOIN q3_match m ON m.layoff_key = l.company_key
    LEFT JOIN serve.hn_company_postings p
           ON p.company_key = m.hn_key AND p.posted_date > l.last_layoff_date
    GROUP BY 1, 2)
SELECT coalesce(stage_group, '(unknown)') AS stage_group, count(*) AS layoff_companies,
       count(*) FILTER (WHERE posted_after)  AS posted_on_hn_after,
       count(*) FILTER (WHERE ai_role_after) AS posted_ai_role_after,
       round(100.0 * count(*) FILTER (WHERE ai_role_after) / count(*), 1) AS pct_ai_role_after
FROM per_company GROUP BY 1 ORDER BY layoff_companies DESC;
