-- hn_07_skills_analysis.sql
-- Question 1: which skills appear most often in job posts, and how do they differ by role?
-- Rule-based: a keyword CASE on the role title assigns a role family; skill shares are counts / posts.
-- Runs in one transaction; rerunnable.
--
--   docker exec -i -w /project de-postgres psql -U postgres -d ai_jobs -v ON_ERROR_STOP=1 -f sql/hn_07_skills_analysis.sql
--
-- Inputs : clean.hn_postings, clean.hn_posting_skills (hn_02_clean.sql)
-- Outputs: public.hn_role_family(text)   keyword rules, one family per post
--          serve.hn_post_roles           one row per post: role family, year, AI-role flag
--          serve.hn_skills_by_role       one row per (role family, skill): share of posts naming the skill
--          serve.hn_skill_trend          one row per (population, year, skill): share of posts, 2025 vs 2026

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Role family from the FIRST role in the title (roles are joined with " / ").
--    Each family is one keyword pattern. If the title matches two or more families
--    ("Backend + Frontend engineers"), the post is 'multiple_roles' instead of a guess.
--    Titles that match no family but name a generic engineering role -> 'software_general'.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.hn_role_family(role_title text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE
RETURN (
  WITH t AS (SELECT lower(split_part(role_title, ' / ', 1)) AS r),
  m AS (
    SELECT f FROM t, LATERAL (VALUES
      ('ml_ai_engineer',         r ~ '\m(machine[- ]learning|ml|mle|ai|llms?|deep learning|genai|nlp|computer vision|perception|applied scientist|research (engineer|scientist)s?|mlops|inference)\M'),
      ('data_science_analytics', r ~ '\m(data scien\w*|data analysts?|analytics|analysts?|statistic\w*)\M' AND r !~ '\manalytics engineer'),
      ('data_engineer',          r ~ '\m(data engineer\w*|data platform|etl|analytics engineers?)\M'),
      ('devops_infra_security',  r ~ '\m(devops|sre|site reliability|infrastructure|infra|platform engineer\w*|cloud|security|devsecops|kubernetes)\M'),
      ('mobile',                 r ~ '\m(ios|android|mobile|react native|flutter)\M'),
      ('full_stack',             r ~ '\m(full[- ]?stack|fullstack|product engineer\w*)\M'),
      ('frontend',               r ~ '\m(front[- ]?end|ui engineer\w*|web developers?)\M'),
      ('backend',                r ~ '\m(back[- ]?end|api|distributed systems)\M'),
      ('embedded_hardware',      r ~ '\m(embedded|firmware|hardware|fpga|electrical|robotics?|controls|mechanical)\M'),
      ('eng_leadership',         r ~ '\m(engineering managers?|head of engineering|vp|director|cto)\M'),
      ('product_design',         r ~ '\m(product managers?|product owners?|designers?|ux)\M')
    ) AS v(f, hit) WHERE hit)
  SELECT CASE
    WHEN role_title IS NULL            THEN 'unknown'
    WHEN (SELECT count(*) FROM m) >= 2 THEN 'multiple_roles'
    WHEN (SELECT count(*) FROM m) = 1  THEN (SELECT f FROM m)
    WHEN (SELECT r FROM t) ~ '\m(engineers?|engineering|developers?|programmers?|swe|eng|software|founding|tech lead|member of technical staff)\M'
                                       THEN 'software_general'
    ELSE 'other'
  END);

COMMENT ON FUNCTION public.hn_role_family(text) IS
  'Role family from keyword rules on the first role in an HN role title (see sql/hn_07_skills_analysis.sql).';

CREATE SCHEMA IF NOT EXISTS serve;
DROP TABLE IF EXISTS serve.hn_skill_trend, serve.hn_skills_by_role, serve.hn_post_roles;

-- ---------------------------------------------------------------------------
-- 2. One row per clean post.
-- ---------------------------------------------------------------------------
CREATE TABLE serve.hn_post_roles (
    post_id      BIGINT PRIMARY KEY REFERENCES clean.hn_postings (post_id),
    role_family  TEXT    NOT NULL,
    post_year    INTEGER NOT NULL CHECK (post_year IN (2025, 2026)),
    thread_month DATE    NOT NULL,
    is_ai_role   BOOLEAN NOT NULL,
    ai_category  TEXT    NOT NULL
);
INSERT INTO serve.hn_post_roles
SELECT post_id, public.hn_role_family(role_title), extract(year FROM thread_month)::int,
       thread_month, is_ai_role, ai_category
FROM clean.hn_postings;

-- ---------------------------------------------------------------------------
-- 3. Skill share by role family. Denominator = all posts in the family (a post that
--    names no skill still counts), so shares are "% of this family's posts".
-- ---------------------------------------------------------------------------
CREATE TABLE serve.hn_skills_by_role (
    role_family        TEXT    NOT NULL,
    skill              TEXT    NOT NULL,
    skill_category     TEXT    NOT NULL,
    n_posts_family     INTEGER NOT NULL CHECK (n_posts_family > 0),
    n_posts_with_skill INTEGER NOT NULL CHECK (n_posts_with_skill BETWEEN 0 AND n_posts_family),
    pct_posts          NUMERIC(5,1) NOT NULL CHECK (pct_posts BETWEEN 0 AND 100),
    pct_all_posts      NUMERIC(5,1) NOT NULL,   -- same skill across every clean post
    lift               NUMERIC(6,2),            -- pct_posts / pct_all_posts: >1 = more typical of this family
    PRIMARY KEY (role_family, skill)
);
WITH fam AS (SELECT role_family, count(*) AS n FROM serve.hn_post_roles GROUP BY 1),
     skills AS (SELECT DISTINCT skill, skill_category FROM clean.hn_posting_skills),
     overall AS (SELECT s.skill, 100.0 * count(*) / (SELECT count(*) FROM clean.hn_postings) AS pct
                 FROM clean.hn_posting_skills s GROUP BY 1),
     hits AS (SELECT r.role_family, s.skill, count(*) AS k
              FROM serve.hn_post_roles r JOIN clean.hn_posting_skills s USING (post_id) GROUP BY 1, 2)
INSERT INTO serve.hn_skills_by_role
SELECT f.role_family, sk.skill, sk.skill_category, f.n,
       coalesce(h.k, 0),
       round(100.0 * coalesce(h.k, 0) / f.n, 1),
       round(o.pct, 1),
       round((100.0 * coalesce(h.k, 0) / f.n) / nullif(o.pct, 0), 2)
FROM fam f CROSS JOIN skills sk
JOIN overall o ON o.skill = sk.skill
LEFT JOIN hits h ON h.role_family = f.role_family AND h.skill = sk.skill;

-- ---------------------------------------------------------------------------
-- 4. Skill share by year, for all posts and for AI-role posts only.
--    2025 = 12 monthly threads, 2026 = 11 (Jan-Nov); shares are per post, so comparable.
-- ---------------------------------------------------------------------------
CREATE TABLE serve.hn_skill_trend (
    population         TEXT    NOT NULL CHECK (population IN ('all_posts', 'ai_roles')),
    post_year          INTEGER NOT NULL CHECK (post_year IN (2025, 2026)),
    skill              TEXT    NOT NULL,
    skill_category     TEXT    NOT NULL,
    n_posts            INTEGER NOT NULL CHECK (n_posts > 0),
    n_posts_with_skill INTEGER NOT NULL CHECK (n_posts_with_skill BETWEEN 0 AND n_posts),
    pct_posts          NUMERIC(5,1) NOT NULL CHECK (pct_posts BETWEEN 0 AND 100),
    PRIMARY KEY (population, post_year, skill)
);
WITH pop AS (
         SELECT 'all_posts' AS population, post_id, post_year FROM serve.hn_post_roles
         UNION ALL
         SELECT 'ai_roles', post_id, post_year FROM serve.hn_post_roles WHERE is_ai_role),
     n AS (SELECT population, post_year, count(*) AS n FROM pop GROUP BY 1, 2),
     skills AS (SELECT DISTINCT skill, skill_category FROM clean.hn_posting_skills),
     hits AS (SELECT p.population, p.post_year, s.skill, count(*) AS k
              FROM pop p JOIN clean.hn_posting_skills s USING (post_id) GROUP BY 1, 2, 3)
INSERT INTO serve.hn_skill_trend
SELECT n.population, n.post_year, sk.skill, sk.skill_category, n.n, coalesce(h.k, 0),
       round(100.0 * coalesce(h.k, 0) / n.n, 1)
FROM n CROSS JOIN skills sk
LEFT JOIN hits h ON h.population = n.population AND h.post_year = n.post_year AND h.skill = sk.skill;

-- ---------------------------------------------------------------------------
-- 5. Checks (fail loudly).
-- ---------------------------------------------------------------------------
DO $$
DECLARE n_clean int; n_roles int; n_skills int; n_cells int; n_fam int; n_bad int;
BEGIN
    SELECT count(*) INTO n_clean FROM clean.hn_postings;
    SELECT count(*) INTO n_roles FROM serve.hn_post_roles;
    SELECT count(DISTINCT skill) INTO n_skills FROM clean.hn_posting_skills;
    SELECT count(DISTINCT role_family) INTO n_fam FROM serve.hn_post_roles;
    SELECT count(*) INTO n_cells FROM serve.hn_skills_by_role;
    IF n_roles <> n_clean THEN
        RAISE EXCEPTION 'hn_post_roles has % rows, clean has %', n_roles, n_clean;
    END IF;
    IF n_cells <> n_fam * n_skills THEN
        RAISE EXCEPTION 'hn_skills_by_role has % rows, expected % families x % skills', n_cells, n_fam, n_skills;
    END IF;
    -- every family's post count must add back up to the clean total
    IF (SELECT sum(n) FROM (SELECT DISTINCT role_family, n_posts_family AS n FROM serve.hn_skills_by_role) x) <> n_clean THEN
        RAISE EXCEPTION 'role-family post counts do not add up to %', n_clean;
    END IF;
    -- skill hits by family must add up to the skill bridge table
    SELECT count(*) INTO n_bad FROM (
        SELECT skill, sum(n_posts_with_skill) AS k FROM serve.hn_skills_by_role GROUP BY 1) a
        JOIN (SELECT skill, count(*) AS k FROM clean.hn_posting_skills GROUP BY 1) b USING (skill)
        WHERE a.k <> b.k;
    IF n_bad > 0 THEN
        RAISE EXCEPTION '% skills whose family counts do not add up to the bridge table', n_bad;
    END IF;
    IF (SELECT sum(n_posts) FROM serve.hn_skill_trend WHERE population = 'all_posts' AND skill = 'Python') <> n_clean THEN
        RAISE EXCEPTION 'yearly post counts do not add up to %', n_clean;
    END IF;
    RAISE NOTICE 'skills OK: % posts in % role families, % skills, % role-skill rows, % trend rows',
        n_roles, n_fam, n_skills, n_cells, (SELECT count(*) FROM serve.hn_skill_trend);
END $$;

COMMIT;
