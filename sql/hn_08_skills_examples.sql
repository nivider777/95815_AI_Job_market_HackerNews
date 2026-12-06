-- hn_08_skills_examples.sql
-- Read-only results for Question 1. Output is saved as skills_outputs.txt (see README).

\pset footer off
\pset null '-'

\echo '=== K1: posts per role family (first role in the title) ==='
SELECT r.role_family, count(*) AS posts, round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS pct,
       count(*) FILTER (WHERE r.is_ai_role) AS ai_role_posts,
       (array_agg(left(split_part(p.role_title, ' / ', 1), 45) ORDER BY md5(p.post_id::text))
            FILTER (WHERE p.role_title IS NOT NULL))[1:2] AS example_titles
FROM serve.hn_post_roles r JOIN clean.hn_postings p USING (post_id)
GROUP BY 1 ORDER BY 2 DESC;

\echo '=== K2: most-mentioned skills across all 7,056 posts ==='
SELECT skill, skill_category, pct_all_posts AS pct_posts
FROM serve.hn_skills_by_role WHERE role_family = 'software_general'
ORDER BY pct_all_posts DESC LIMIT 15;

\echo '=== K3: top 5 skills inside each role family (families with >= 70 posts) ==='
SELECT role_family, n_posts_family AS posts,
       string_agg(skill || ' ' || pct_posts || '%', ', ' ORDER BY pct_posts DESC) AS top_skills
FROM (SELECT *, row_number() OVER (PARTITION BY role_family ORDER BY pct_posts DESC, skill) AS rn
      FROM serve.hn_skills_by_role
      WHERE n_posts_family >= 70 AND role_family NOT IN ('unknown', 'other', 'multiple_roles')) x
WHERE rn <= 5 GROUP BY 1, 2 ORDER BY 2 DESC;

\echo '=== K4: most distinctive skills per family (lift = share in family / share overall; share >= 5%) ==='
SELECT role_family,
       string_agg(skill || ' ' || pct_posts || '% (x' || lift || ')', ', ' ORDER BY lift DESC) AS distinctive
FROM (SELECT *, row_number() OVER (PARTITION BY role_family ORDER BY lift DESC) AS rn
      FROM serve.hn_skills_by_role
      WHERE n_posts_family >= 70 AND pct_posts >= 5
        AND role_family NOT IN ('unknown', 'other', 'multiple_roles')) x
WHERE rn <= 4 GROUP BY 1 ORDER BY 1;

\echo '=== K5: ML/AI engineers vs general software engineers (share of posts, %) ==='
SELECT a.skill, a.pct_posts AS ml_ai_engineer, b.pct_posts AS software_general,
       a.pct_posts - b.pct_posts AS difference_pts
FROM serve.hn_skills_by_role a
JOIN serve.hn_skills_by_role b ON b.skill = a.skill AND b.role_family = 'software_general'
WHERE a.role_family = 'ml_ai_engineer' AND greatest(a.pct_posts, b.pct_posts) >= 5
ORDER BY difference_pts DESC;

\echo '=== K6: change 2025 -> 2026, all posts (3,977 and 3,079 posts; skills at >= 3%; |z| >= 2 = likely real) ==='
SELECT skill, max(pct_posts) FILTER (WHERE post_year = 2025) AS pct_2025,
       max(pct_posts) FILTER (WHERE post_year = 2026) AS pct_2026,
       max(pct_posts) FILTER (WHERE post_year = 2026) - max(pct_posts) FILTER (WHERE post_year = 2025) AS change_pts,
       -- two-proportion z-test: |z| >= 2 is roughly significant at the 5 percent level
       round(((sum(n_posts_with_skill) FILTER (WHERE post_year = 2026))::numeric / max(n_posts) FILTER (WHERE post_year = 2026)
            - (sum(n_posts_with_skill) FILTER (WHERE post_year = 2025))::numeric / max(n_posts) FILTER (WHERE post_year = 2025))
         / nullif(sqrt((sum(n_posts_with_skill)::numeric / sum(n_posts)) * (1 - sum(n_posts_with_skill)::numeric / sum(n_posts))
                       * (1.0 / max(n_posts) FILTER (WHERE post_year = 2025) + 1.0 / max(n_posts) FILTER (WHERE post_year = 2026))), 0), 2) AS z
FROM serve.hn_skill_trend WHERE population = 'all_posts'
GROUP BY 1 HAVING max(pct_posts) >= 3 ORDER BY change_pts DESC;

\echo '=== K7: change 2025 -> 2026, AI-role posts only (631 and 491 posts; skills at >= 4%; |z| >= 2 = likely real) ==='
SELECT skill, max(pct_posts) FILTER (WHERE post_year = 2025) AS pct_2025,
       max(pct_posts) FILTER (WHERE post_year = 2026) AS pct_2026,
       max(pct_posts) FILTER (WHERE post_year = 2026) - max(pct_posts) FILTER (WHERE post_year = 2025) AS change_pts,
       -- two-proportion z-test: |z| >= 2 is roughly significant at the 5 percent level
       round(((sum(n_posts_with_skill) FILTER (WHERE post_year = 2026))::numeric / max(n_posts) FILTER (WHERE post_year = 2026)
            - (sum(n_posts_with_skill) FILTER (WHERE post_year = 2025))::numeric / max(n_posts) FILTER (WHERE post_year = 2025))
         / nullif(sqrt((sum(n_posts_with_skill)::numeric / sum(n_posts)) * (1 - sum(n_posts_with_skill)::numeric / sum(n_posts))
                       * (1.0 / max(n_posts) FILTER (WHERE post_year = 2025) + 1.0 / max(n_posts) FILTER (WHERE post_year = 2026))), 0), 2) AS z
FROM serve.hn_skill_trend WHERE population = 'ai_roles'
GROUP BY 1 HAVING max(pct_posts) >= 4 ORDER BY change_pts DESC;
