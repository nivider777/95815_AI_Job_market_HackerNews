-- hn_03_verify_and_examples.sql
-- Read-only. Final counts, before/after examples of each cleaning rule, and first answers.
-- Output is saved as query_outputs.txt (see README).

\pset footer off
\pset null '(null)'

\echo '=== V1: row reconciliation (raw = clean + rejected) ==='
SELECT c.raw_posts::int                                  AS raw_posts,
       (SELECT count(*) FROM clean.hn_postings)          AS clean_posts,
       (SELECT count(*) FROM clean.hn_rejected)          AS rejected_posts,
       c.raw_posts::int = (SELECT count(*) FROM clean.hn_postings)
                        + (SELECT count(*) FROM clean.hn_rejected) AS reconciles,
       (SELECT count(*) FROM clean.hn_posting_skills)    AS skill_rows,
       (SELECT count(DISTINCT skill) FROM clean.hn_posting_skills) AS distinct_skills
FROM staging.hn_counts c;

\echo '=== V2: coverage ==='
SELECT min(thread_month) AS first_month, max(thread_month) AS last_month,
       count(DISTINCT thread_month) AS threads,
       count(DISTINCT company_key) FILTER (WHERE company_flag IS NULL) AS distinct_companies
FROM clean.hn_postings;

\echo '=== V3: missing values in clean.hn_postings (not imputed) ==='
SELECT count(*) FILTER (WHERE role_title IS NULL)        AS role_missing,
       count(*) FILTER (WHERE location_raw IS NULL)      AS location_missing,
       count(*) FILTER (WHERE work_mode IS NULL)         AS work_mode_missing,
       count(*) FILTER (WHERE employment_type IS NULL)   AS employment_type_missing,
       count(*) FILTER (WHERE salary_min IS NULL)        AS salary_missing,
       count(*)                                          AS total
FROM clean.hn_postings;

\echo '=== E1: free-text header -> columns (pipe format) ==='
SELECT post_id, left(split_part(description, E'\n', 1), 70) AS header_line,
       company_name, role_title, location_raw, work_mode, employment_type
FROM clean.hn_postings
WHERE header_format = 'pipe' AND role_title IS NOT NULL AND location_raw IS NOT NULL
ORDER BY post_id DESC LIMIT 5;

\echo '=== E2: header formats that are not pipe-separated ==='
SELECT header_format, count(*) AS posts,
       (array_agg(left(split_part(description, E'\n', 1), 60) ORDER BY post_id))[1] AS example_header,
       (array_agg(company_name ORDER BY post_id))[1] AS parsed_company
FROM clean.hn_postings GROUP BY 1 ORDER BY 2 DESC;

\echo '=== E3: company normalization (YC tags, suffixes, domains) ==='
SELECT company_raw, company_name, company_key
FROM clean.hn_postings
WHERE company_raw <> company_name AND company_flag IS NULL
  AND company_raw ~* '\(yc|\.(com|ai|io)|, ?inc|gmbh|ltd|^\W'
ORDER BY post_id DESC LIMIT 8;

\echo '=== E4: company names flagged, kept but excluded from joins ==='
SELECT company_flag, count(*) AS posts, (array_agg(left(company_raw, 60) ORDER BY post_id))[1:3] AS examples
FROM clean.hn_postings WHERE company_flag IS NOT NULL GROUP BY 1;

\echo '=== E5: salary text -> annual numbers (incl. monthly/hourly, non-USD) ==='
SELECT post_id, salary_currency AS cur, salary_period AS period,
       salary_min, salary_max, salary_annual_min, salary_annual_max,
       substring(description from '(?:C|US|CA)?[$€£][0-9][^\n]{0,30}') AS source_text
FROM clean.hn_postings
WHERE salary_min IS NOT NULL
  AND (salary_period <> 'year' OR salary_currency <> 'USD')
ORDER BY salary_period DESC, salary_currency, post_id DESC LIMIT 8;

\echo '=== E6: funding figures are NOT read as salary ==='
SELECT post_id, salary_annual_min, salary_annual_max,
       substring(description from '(?i)(?:raised|series [a-e]|valuation)[^\n]{0,45}') AS funding_text
FROM clean.hn_postings
WHERE description ~* 'raised \$[0-9.]+\s*(m|b|million|billion)'
ORDER BY post_id DESC LIMIT 5;

\echo '=== E7: salary values set to NULL, flag kept ==='
SELECT salary_flag, count(*) FROM clean.hn_postings WHERE salary_flag IS NOT NULL GROUP BY 1;

\echo '=== E8: role taken from the body when the header has none ==='
SELECT post_id, left(split_part(description, E'\n', 1), 50) AS header_line, left(role_title, 70) AS role_from_body
FROM clean.hn_postings WHERE role_source = 'body' ORDER BY post_id DESC LIMIT 5;

\echo '=== E9: rejected posts by reason, with an example ==='
SELECT reason, count(*) AS posts,
       left(regexp_replace(regexp_replace(replace(replace((array_agg(raw_text ORDER BY post_id))[1],
            '&#x27;', ''''), '&#x2F;', '/'), '<[^>]+>|\s+', ' ', 'g'),
            '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+', '[email removed]', 'g'), 70) AS example
FROM clean.hn_rejected GROUP BY 1 ORDER BY 2 DESC;

\echo '=== E10: AI classification ==='
SELECT ai_category, count(*) AS posts, round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS pct,
       (array_agg(left(role_title, 50) ORDER BY post_id DESC) FILTER (WHERE role_title IS NOT NULL))[1:2] AS example_roles
FROM clean.hn_postings GROUP BY 1 ORDER BY 2 DESC;

\echo '=== Q1: posts per month and AI share ==='
SELECT to_char(thread_month, 'YYYY-MM') AS month, count(*) AS posts,
       round(100.0 * avg((ai_category = 'ai_role')::int), 1) AS pct_ai_role,
       round(100.0 * avg((ai_category <> 'non_ai')::int), 1) AS pct_ai_any
FROM clean.hn_postings GROUP BY 1 ORDER BY 1;

\echo '=== Q2: top skills, AI roles vs other posts ==='
SELECT s.skill, s.skill_category,
       count(*) FILTER (WHERE p.ai_category = 'ai_role')  AS ai_role_posts,
       count(*) FILTER (WHERE p.ai_category <> 'ai_role') AS other_posts
FROM clean.hn_posting_skills s JOIN clean.hn_postings p USING (post_id)
GROUP BY 1, 2 ORDER BY ai_role_posts DESC LIMIT 15;

\echo '=== Q3: median stated USD pay (annual midpoint) by AI category ==='
SELECT ai_category, count(*) AS n,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY (salary_annual_min + salary_annual_max) / 2.0) AS median_mid_usd
FROM clean.hn_postings WHERE salary_currency = 'USD' GROUP BY 1 ORDER BY 1;

\echo '=== Q4: work mode by AI category (%) ==='
SELECT ai_category,
       round(100.0 * avg((work_mode = 'remote')::int), 1) AS pct_remote,
       round(100.0 * avg((work_mode = 'hybrid')::int), 1) AS pct_hybrid,
       round(100.0 * avg((work_mode = 'onsite')::int), 1) AS pct_onsite
FROM clean.hn_postings WHERE work_mode IS NOT NULL GROUP BY 1 ORDER BY 1;
