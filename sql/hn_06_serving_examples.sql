-- hn_06_serving_examples.sql
-- Read-only checks and examples for the serving tables built by hn_05.
-- Output is saved as serving_outputs.txt (see README).

\pset footer off
\pset null '-'

\echo '=== S1: serving row counts ==='
SELECT (SELECT count(*) FROM clean.hn_postings)                              AS clean_posts,
       (SELECT count(*) FROM clean.hn_postings WHERE company_flag IS NOT NULL) AS flagged_names_excluded,
       (SELECT count(*) FROM serve.hn_company_postings)                      AS serving_posts,
       (SELECT count(*) FROM serve.hn_company_summary)                       AS companies,
       (SELECT count(*) FROM serve.hn_company_summary WHERE n_ai_role_posts > 0) AS companies_with_ai_roles;

\echo '=== S2: why names were excluded from the join ==='
SELECT company_flag, count(*) AS posts,
       (array_agg(left(company_raw, 45) ORDER BY post_id DESC))[1:3] AS examples
FROM clean.hn_postings WHERE company_flag IS NOT NULL GROUP BY 1 ORDER BY 2 DESC;

\echo '=== S3: shared key function on layoffs-style names ==='
SELECT n AS name, public.company_key(n) AS company_key
FROM unnest(ARRAY['Monday.com', 'HubSpot, Inc.', 'Hubspot', 'Scale AI', 'Kombo (YC S22)',
                  'Booking.com', 'Zendesk Inc']) AS n;

\echo '=== S4: header repairs that recovered the real employer ==='
SELECT company_name, left(split_part(description, E'\n', 1), 75) AS original_header, role_title
FROM clean.hn_postings
WHERE company_flag IS NULL
  AND split_part(description, E'\n', 1) !~* ('^\W*' || regexp_replace(company_name, '([.*+?^${}()|\[\]\\])', '\\\1', 'g'))
  AND header_format = 'pipe'
ORDER BY post_id DESC LIMIT 6;

\echo '=== S5: one company, several spellings, one key ==='
SELECT s.company_key, s.name_variants, array_agg(DISTINCT p.company_name) AS spellings
FROM serve.hn_company_summary s JOIN serve.hn_company_postings p USING (company_key)
WHERE s.name_variants > 1 GROUP BY 1, 2 ORDER BY 2 DESC, 1 LIMIT 6;

\echo '=== S6: most frequent posters ==='
SELECT company_name, n_posts, n_ai_role_posts, months_active, first_posted, last_posted
FROM serve.hn_company_summary ORDER BY n_posts DESC, company_name LIMIT 10;

\echo '=== S7: short keys to review by hand when they match ==='
SELECT count(*) AS short_key_companies,
       (array_agg(company_name ORDER BY n_posts DESC))[1:10] AS examples
FROM serve.hn_company_summary WHERE key_is_short;

\echo '=== S8: sample of the post-level join table ==='
SELECT post_id, company_name, company_key, posted_date, ai_category, left(role_title, 40) AS role_title, hn_url
FROM serve.hn_company_postings ORDER BY post_id DESC LIMIT 5;
