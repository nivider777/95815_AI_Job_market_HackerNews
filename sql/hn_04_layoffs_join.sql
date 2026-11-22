-- hn_04_layoffs_join.sql
-- Q3 integration preview: layoff companies (2025-2026) that posted on HN after their last layoff.
-- Needs clean.layoffs from the Layoffs pipeline (sql/03_clean.sql) in the SAME database.
-- Read-only.

\pset footer off

WITH lay AS (
    SELECT regexp_replace(lower(company), '[^a-z0-9]', '', 'g') AS company_key,
           company, industry, stage, max(date) AS last_layoff
    FROM clean.layoffs
    WHERE date >= DATE '2025-01-01'
    GROUP BY 1, 2, 3, 4
)
SELECT l.company, l.industry, l.stage, l.last_layoff,
       count(p.*)                                          AS hn_posts_after_layoff,
       count(p.*) FILTER (WHERE p.ai_category = 'ai_role') AS ai_role_posts_after
FROM lay l
JOIN clean.hn_postings p
  ON p.company_key = l.company_key
 AND p.company_flag IS NULL
 AND p.posted_at::date > l.last_layoff
GROUP BY 1, 2, 3, 4
ORDER BY hn_posts_after_layoff DESC;
