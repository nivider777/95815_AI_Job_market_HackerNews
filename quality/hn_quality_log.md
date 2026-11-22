# HN 'Who is hiring?' - data quality log
Generated 2026-11-22 23:09 UTC by flatten_hn.py

## Row reconciliation
- Raw top-level posts: **7180** across 23 monthly threads (2025-01 to 2026-11)
- Accepted: **7076** | Rejected: **104** | check raw = accepted + rejected: PASS
- Skill rows (bridge table): 17266
- Nested replies under posts (not job posts, not flattened): 2273

## Header format (first line of post)
- pipe: 6386 (90.2%)
- freeform: 386 (5.5%)
- dash: 162 (2.3%)
- pipe_partial: 142 (2.0%)

## AI classification
- non_ai: 3053 (43.1%)
- ai_adjacent: 2907 (41.1%)
- ai_role: 1116 (15.8%)
- ai_role = AI term in the parsed role title; ai_adjacent = AI term only elsewhere in text

## All issue counters
| issue | count | % of accepted | handling |
|---|---|---|---|
| company:distinct | 3211 | 45.4% |  |
| company:generic_or_anonymous | 59 | 0.8% | kept, company_flag set; excluded from joins |
| company:multiple_posts_same_month(groups) | 58 | 0.8% | kept, count stored in company_month_posts |
| company:normalized | 1373 | 19.4% | YC tags, suffixes, domains stripped; raw kept |
| company:posted_in_6plus_months | 237 | 3.3% |  |
| company:sentence_not_name | 197 | 2.8% | kept, company_flag set; excluded from joins |
| company:url_first_header | 4 | 0.1% | header began with a URL; next segment used as company |
| company:yc_tag_removed | 223 | 3.2% | removed from name |
| header:no_pipe_dash | 164 | 2.3% | split on dashes instead |
| header:no_pipe_freeform | 469 | 6.6% | company from text before 'is hiring'/punctuation |
| header:only_one_pipe | 142 | 2.0% | parsed best-effort |
| missing:location | 652 | 9.2% | left NULL |
| missing:role | 1570 | 22.2% | left NULL |
| missing:salary | 5377 | 76.0% | left NULL (not imputed) |
| missing:work_mode | 726 | 10.3% | left NULL |
| rejected:deleted_or_empty | 1 | 0.0% | excluded (no content) |
| rejected:duplicate_text_same_month | 7 | 0.1% | excluded, first occurrence kept |
| rejected:flagged_or_dead | 9 | 0.1% | excluded (moderated by HN) |
| rejected:job_seeker_not_employer | 6 | 0.1% | excluded (candidate posted in hiring thread) |
| rejected:no_company_name | 3 | 0.0% | excluded |
| rejected:not_a_job_post | 72 | 1.0% | excluded (meta comment) |
| rejected:position_filled_or_closed | 6 | 0.1% | excluded (poster marked it filled/closed) |
| role:multiple_unspecified | 206 | 2.9% | 'Multiple roles' with no titles; role NULL |
| role:taken_from_body | 907 | 12.8% | short title-like body lines used; role_source='body' |
| salary:annualized_from_hour | 37 | 0.5% | annualized: month x12, hour x2080 |
| salary:annualized_from_month | 23 | 0.3% | annualized: month x12, hour x2080 |
| salary:implausible_amount | 32 | 0.5% | salary set NULL, flag kept |
| salary:min_gt_max | 5 | 0.1% | salary set NULL, flag kept |
| salary:non_usd | 200 | 2.8% | kept with currency; not converted |
| salary:parsed | 1662 | 23.5% |  |
