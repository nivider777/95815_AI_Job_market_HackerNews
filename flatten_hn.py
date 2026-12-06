"""
Flatten raw HN "Who is hiring?" JSON into analysis-ready CSVs.

Input : raw/hn_hiring/<YYYY-MM>_<story_id>.json + manifest.json   (never modified)
Output: staging/hn_postings.csv          one row per accepted job post
        staging/hn_posting_skills.csv    one row per (post, skill)  -- bridge table
        staging/hn_rejected.csv          every excluded post with its reason
        quality/hn_quality_log.md        counts for every quality issue found

Critical issues raise and stop the run:
  * a thread file missing / comment count differs from manifest
  * raw posts != accepted + rejected
  * duplicate post ids

Run:  python3 flatten_hn.py
"""
import csv
import glob
import html
import json
import re
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path

RAW = Path("raw/hn_hiring")
STG = Path("staging")
QLOG = Path("quality")

# ---------------------------------------------------------------- text helpers
TAG_A = re.compile(r'<a\s+href="([^"]*)"[^>]*>(.*?)</a>', re.S)
TAG_ANY = re.compile(r"<[^>]+>")


def html_to_text(s):
    """HN comment HTML -> plain text. <p> becomes newline; links keep their URL."""
    s = s or ""
    s = s.replace("<p>", "\n")
    s = TAG_A.sub(lambda m: html.unescape(m.group(1)), s)
    s = TAG_ANY.sub("", s)
    s = html.unescape(s)
    return re.sub(r"[ \t]+", " ", s).strip()


# --------------------------------------------------------- header-line parsing
ROLE_WORDS = re.compile(
    r"\b(engineers?|engineering|developers?|scientists?|researchers?|architects?|"
    r"designers?|managers?|leads?|analysts?|sre|devops|intern(ship)?s?|head of|"
    r"director|vp|cto|founding|staff|principal|senior|sr\.?|junior|programmer|"
    r"specialist|consultant|recruiter|product|marketing|sales|account executive|"
    r"technician|operations|ml|ai|data)\b", re.I)
MULTI_ROLE = re.compile(r"\b(multiple|various|several|many|lots of|all)\s+(roles|positions|"
                        r"openings|engineering roles)\b|\bhiring across\b", re.I)
BODY_ROLE = re.compile(r"\b(engineers?|developers?|scientists?|researchers?|designers?|"
                       r"architects?|analysts?|sre|devops|product managers?|"
                       r"engineering managers?|tech lead)\b", re.I)
BODY_NOT_TITLE = re.compile(r"\b(you|your|we|we're|our|i|i'm|experience|years?|"
                            r"certifications?|e\.g\.|required|preferred|looking|excited|"
                            r"ideally|familiarity|knowledge|ability|strong)\b", re.I)
JOB_SEEKER = re.compile(r"^(hi\W*\s*)?(hn\W*\s*)?(i'm|i am|my name is)\b", re.I)
SEEKER_CUE = re.compile(r"looking for (opportunities|a (new )?(role|job|position))|years of experience|"
                        r"^(hi\W*\s*)?(i'm|i am) (a|an)\s|i'm applying|open to work|my (resume|cv|portfolio)",
                        re.I)
EMPLOYER_CUE = re.compile(r"\bhir(e|ing)\b|recruit|our (team|company|venture)|join (us|our)|we're|we are",
                          re.I)
TYPE_WORDS = re.compile(r"\b(full[- ]?time|part[- ]?time|contract(or)?|freelance|"
                        r"intern(ship)?|ft|pt|permanent)\b", re.I)
REMOTE_WORDS = re.compile(r"\b(remote|hybrid|on[- ]?site|onsite|in[- ]office|wfh)\b", re.I)
URL_RE = re.compile(r"https?://\S+|\bwww\.\S+", re.I)
MONEY_HINT = re.compile(r"[$€£]|\b(usd|eur|gbp|cad|salary|equity|k\b)", re.I)
LOC_HINT = re.compile(
    r"\b(remote|hybrid|onsite|on-site|usa|us|uk|eu|europe|canada|ny|nyc|sf|"
    r"san francisco|bay area|london|berlin|new york|boston|seattle|austin|"
    r"toronto|paris|amsterdam|chicago|los angeles|la|denver|worldwide|"
    r"anywhere|global|timezone|est|pst|cet|utc)\b|,\s*[A-Z]{2}\b", re.I)


ROLE_NOUN = r"(engineers?|developers?|scientists?|designers?|analysts?|interns?(?:hips?)?|" \
            r"devops|sre|programmers?|consultants?|managers?|researchers?|leads?)"
ENDS_WITH_ROLE = re.compile(ROLE_NOUN + r"\s*(\(.*\))?\s*$", re.I)
HAS_ROLE_NOUN = re.compile(r"\b" + ROLE_NOUN + r"\b", re.I)
NOT_A_NAME = re.compile(r"^(remote|fully remote|onsite|on-site|hybrid|location|title|role|roles|"
                        r"position|positions|hiring|we are hiring|we're hiring|full[- ]?time|"
                        r"part[- ]?time|contract)\b", re.I)
SEEKER_TEMPLATE = re.compile(r"^\s*location:.*\n\s*remote:.*\n\s*willing to relocate", re.I)


def looks_like_company(seg):
    """A header segment that is plausibly an employer name (not role/location/type/pay/url)."""
    return (0 < len(seg) <= 40 and not HAS_ROLE_NOUN.search(seg) and not LOC_HINT.search(seg)
            and not TYPE_WORDS.search(seg) and not REMOTE_WORDS.search(seg)
            and not URL_RE.search(seg) and not (MONEY_HINT.search(seg) and re.search(r"\d", seg)))


def pick_company(parts, issues):
    """Reorder header segments so the employer comes first.
    'Company - Role' in one field -> split it; 'Role | Company | ...' -> swap the first two."""
    seg0 = parts[0]
    halves = re.split(r"\s+[-–—]\s+", seg0, 1)
    if len(halves) == 2 and not ENDS_WITH_ROLE.search(halves[0]) and (
            HAS_ROLE_NOUN.search(halves[1]) or TYPE_WORDS.search(halves[1])
            or REMOTE_WORDS.search(halves[1]) or LOC_HINT.search(halves[1])):
        issues["company:split_company_dash_role"] += 1
        return [halves[0].strip(), halves[1].strip()] + parts[1:]
    if ENDS_WITH_ROLE.search(seg0) and len(parts) > 1 and looks_like_company(parts[1]):
        issues["company:role_first_header"] += 1
        return [parts[1], parts[0]] + parts[2:]
    return parts


def split_header(first_line):
    parts = [p.strip() for p in re.split(r"\s*\|\s*", first_line) if p.strip()]
    return parts


def classify_parts(parts):
    """Assign header segments (after company) to role / location / type."""
    role, loc, etype = [], [], []
    for p in parts[1:]:
        if URL_RE.fullmatch(p) or len(p) > 120:
            continue
        has_loc = bool(LOC_HINT.search(p))
        has_role = bool(ROLE_WORDS.search(p))
        has_type = bool(TYPE_WORDS.search(p))
        has_money = bool(MONEY_HINT.search(p)) and re.search(r"\d", p)
        if has_money and not has_role:
            continue
        if has_type and not has_role and not has_loc:
            etype.append(p)
        elif has_loc and not has_role:
            loc.append(p)
        elif has_role:
            role.append(p)
        elif not loc:
            loc.append(p)  # unlabelled short segment: most often a city
    return role, loc, etype


# ---------------------------------------------------------------- company name
YC_TAG = re.compile(r"\(\s*yc\s*[a-z]?\d{2}\s*\)|\byc\s*[swfx]\d{2}\b", re.I)
SUFFIX = re.compile(r"[,\s]+(inc|llc|ltd|gmbh|corp|corporation|co|bv|sa|ag|plc)\.?$", re.I)
DOMAIN = re.compile(r"\.(com|ai|io|co|dev|app|xyz|org|net|tech|so|sh)$", re.I)


def clean_company(raw):
    name = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", raw)  # markdown link [X](url) -> X
    name = re.sub(r"^\s*\[([^\]]+)\]\s*$", r"\1", name)   # whole name in [brackets] -> unwrap
    m = re.fullmatch(r"\s*(?:https?://)?(?:www\.)?([a-z0-9-]+)\.[a-z.]{2,10}/?\s*", name, re.I)
    if m:                                                     # bare URL -> its domain name
        name = m.group(1)
    name = YC_TAG.sub("", name)
    name = re.sub(r"\(.*?\)|\[.*?\]", "", name)  # other parentheticals and [notes]
    name = re.split(r"\s*[\[(]", name, 1)[0]       # unclosed "[" or "(" -> cut there
    name = re.split(r"\s*,", name, 1)[0]            # "Name, Switzerland" / "Name, Inc" -> Name
    name = URL_RE.sub("", name)
    name = re.sub(r"^[^\w]+|[^\w.!)]+$", "", name)   # leading #, **, /, trailing junk
    name = re.sub(r"https?://", "", name).strip(" -–—:/")
    name = SUFFIX.sub("", name).strip()
    name = DOMAIN.sub("", name).strip()
    name = re.sub(r"\s+", " ", name)
    key = re.sub(r"[^a-z0-9]", "", name.lower())   # join key for other datasets
    return name, key


GENERIC_COMPANY = {"company", "stealth", "stealthstartup", "stealthmode", "startup",
                   "confidential", "anonymous", "na", "tbd", "us", "we", "hiring",
                   "dronestartup", "ourcompany", "mycompany", "stealthcompany"}

# ---------------------------------------------------------------------- salary
NUM = r"(\d{1,3}(?:[.,]\d{3})+|\d+(?:\.\d+)?)\s*([kK])?"
CUR = r"(\$|€|£|USD|EUR|GBP|CAD|US\$|C\$)"
RANGE_RE = re.compile(
    CUR + r"\s?" + NUM + r"\s*(?:-|–|—|~|to)\s*" + r"(?:\$|€|£|USD|EUR|GBP|CAD|US\$|C\$)?\s?" + NUM
    + r"(\s*(?:/|per\s+)\s*(?:yr|year|annum|month|mo|hour|hr|h)\b)?", re.I)
SINGLE_RE = re.compile(CUR + r"\s?" + NUM +
                       r"(\s*(?:/|per\s+)\s*(?:yr|year|annum|month|mo|hour|hr|h)\b)?", re.I)
CUR_MAP = {"$": "USD", "us$": "USD", "usd": "USD", "€": "EUR", "eur": "EUR",
           "£": "GBP", "gbp": "GBP", "cad": "CAD", "c$": "CAD"}


def to_number(num, k):
    v = float(num.replace(",", "")) if re.fullmatch(r"\d{1,3}(,\d{3})+", num) \
        else float(num.replace(".", "").replace(",", "")) if re.fullmatch(r"\d{1,3}(\.\d{3})+", num) \
        else float(num)
    return v * 1000 if k else v


def period_of(txt):
    t = (txt or "").lower()
    if re.search(r"hour|hr|\bh\b", t):
        return "hour"
    if re.search(r"month|mo", t):
        return "month"
    return "year"


BIG_UNIT = re.compile(r"\s*(m\b|mm\b|b\b|bn\b|t\b|million|billion|trillion|\+?\s*arr)", re.I)


def _salary_candidates(text):
    """Yield (cur, lo, hi, per_text) for money figures that look like pay, skipping
    funding/revenue/market figures such as '$20M', '$5T', '$1 million ARR'."""
    used = []
    for m in RANGE_RE.finditer(text):
        if BIG_UNIT.match(text, m.end()):
            continue
        cur, n1, k1, n2, k2, per = m.groups()
        k1 = k1 or k2                       # "$150-200k" -> both thousands
        used.append(m.span())
        yield cur, to_number(n1, k1), to_number(n2, k2), per
    for m in SINGLE_RE.finditer(text):
        if any(a <= m.start() < b for a, b in used):
            continue
        cur, n1, k1, per = m.groups()
        if BIG_UNIT.match(text, m.end()):
            continue
        # a bare "$7" or "$100" is noise unless it carries k, thousands, or a period
        if not (k1 or per or re.search(r"\d{4,}|\d{1,3}[.,]\d{3}", n1)):
            continue
        v = to_number(n1, k1)
        yield cur, v, v, per


def parse_salary(text):
    """Return (min, max, currency, period, annual_min, annual_max, flag) or None.
    First plausible candidate wins; if only implausible ones exist, return flagged."""
    first_bad = None
    for cur, lo, hi, per in _salary_candidates(text):
        period = period_of(per)
        mult = {"year": 1, "month": 12, "hour": 2080}[period]
        alo, ahi = lo * mult, hi * mult
        flag = ("min_gt_max" if alo > ahi else
                "implausible_amount" if alo < 15000 or ahi > 1_500_000 else "")
        row = (lo, hi, CUR_MAP.get(cur.lower(), cur.upper()), period, alo, ahi, flag)
        if not flag:
            return row
        first_bad = first_bad or row
    return first_bad


# ---------------------------------------------------------------------- skills
SKILLS = {
    # language
    "Python": ("language", r"\bpython\b"), "TypeScript": ("language", r"\btypescript\b"),
    "JavaScript": ("language", r"\bjavascript\b"), "Rust": ("language", r"\brust\b"),
    "Go": ("language", r"\bgolang\b|\bgo\s*(?:,|/|\)|lang)"), "Java": ("language", r"\bjava\b"),
    "C++": ("language", r"\bc\+\+"), "Scala": ("language", r"\bscala\b"),
    "Kotlin": ("language", r"\bkotlin\b"), "Ruby": ("language", r"\bruby\b|\brails\b"),
    "Elixir": ("language", r"\belixir\b"), "SQL": ("language", r"\bsql\b"),
    "Swift": ("language", r"\bswift\b"), "C#": ("language", r"\bc#|\.net\b"),
    # AI / ML
    "LLM": ("ai_ml", r"\bllms?\b|large language model"), "RAG": ("ai_ml", r"\brag\b|retrieval[- ]augmented"),
    "PyTorch": ("ai_ml", r"\bpytorch\b"), "TensorFlow": ("ai_ml", r"\btensorflow\b"),
    "JAX": ("ai_ml", r"\bjax\b"), "CUDA": ("ai_ml", r"\bcuda\b"),
    "LangChain": ("ai_ml", r"\blangchain\b"), "Hugging Face": ("ai_ml", r"hugging\s?face"),
    "Computer Vision": ("ai_ml", r"computer vision"), "NLP": ("ai_ml", r"\bnlp\b|natural language processing"),
    "MLOps": ("ai_ml", r"\bmlops\b"), "AI Agents": ("ai_ml", r"\bagentic\b|\b(ai|llm|autonomous|coding|software|voice)[- ]agents?\b"),
    "Fine-tuning": ("ai_ml", r"fine[- ]?tun"), "Vector DB": ("ai_ml", r"vector (db|database|search)|pgvector|pinecone|weaviate"),
    "OpenAI API": ("ai_ml", r"\bopenai\b"), "Reinforcement Learning": ("ai_ml", r"reinforcement learning|\brlhf\b"),
    # data
    "Spark": ("data", r"\bspark\b"), "Kafka": ("data", r"\bkafka\b"), "Airflow": ("data", r"\bairflow\b"),
    "dbt": ("data", r"\bdbt\b"), "Snowflake": ("data", r"\bsnowflake\b"),
    "PostgreSQL": ("data", r"\bpostgres(ql)?\b"), "MongoDB": ("data", r"\bmongo(db)?\b"),
    "ClickHouse": ("data", r"\bclickhouse\b"),
    # infra / cloud
    "AWS": ("cloud_infra", r"\baws\b"), "GCP": ("cloud_infra", r"\bgcp\b|google cloud"),
    "Azure": ("cloud_infra", r"\bazure\b"), "Kubernetes": ("cloud_infra", r"\bkubernetes\b|\bk8s\b"),
    "Docker": ("cloud_infra", r"\bdocker\b"), "Terraform": ("cloud_infra", r"\bterraform\b"),
    # web
    "React": ("web", r"\breact\b(?![\s-]*native)"),
    "React Native": ("web", r"\breact[\s-]*native\b"), "Node.js": ("web", r"\bnode(\.js|js)?\b"),
    "Next.js": ("web", r"\bnext\.?js\b"), "Django": ("web", r"\bdjango\b"),
}
SKILL_RE = {s: re.compile(p, re.I) for s, (_, p) in SKILLS.items()}

AI_ROLE_RE = re.compile(
    r"\b(ai|a\.i\.|ml|machine learning|llms?|deep learning|nlp|computer vision|"
    r"data scien\w*|applied scien\w*|research (engineer|scientist)|mlops|genai|"
    r"generative|perception|inference|agentic|ai agents?)\b", re.I)
AI_TEXT_RE = re.compile(
    r"\b(ai|machine learning|ml|llms?|deep learning|nlp|computer vision|pytorch|"
    r"tensorflow|generative|genai|rag|mlops|data scien\w*|agentic)\b", re.I)


# ------------------------------------------------------------------------ main
def main():
    STG.mkdir(exist_ok=True)
    QLOG.mkdir(exist_ok=True)
    manifest = json.loads((RAW / "manifest.json").read_text())
    issues = Counter()
    notes = defaultdict(list)

    raw_posts = []
    for m in manifest:
        f = RAW / m["file"]
        if not f.exists():
            raise SystemExit(f"CRITICAL: missing raw file {f}")
        tree = json.loads(f.read_text(encoding="utf-8"))
        kids = tree.get("children", [])
        if len(kids) != m["top_level_comments"]:
            raise SystemExit(f"CRITICAL: {f.name} has {len(kids)} posts, manifest says "
                             f"{m['top_level_comments']}")
        for c in kids:
            raw_posts.append((m["month"], m["story_id"], c))

    ids = [c["id"] for _, _, c in raw_posts]
    if len(ids) != len(set(ids)):
        raise SystemExit("CRITICAL: duplicate post ids in raw data")

    accepted, rejected, skill_rows = [], [], []
    seen_text = {}

    for month, story_id, c in raw_posts:
        base = {"post_id": c["id"], "thread_month": month, "story_id": story_id}

        def reject(reason, detail=""):
            issues["rejected:" + reason] += 1
            rejected.append({**base, "reason": reason, "detail": detail[:200],
                             "raw_text": (c.get("text") or "")[:500]})

        raw_html = c.get("text") or ""
        if not raw_html or c.get("author") is None:
            reject("deleted_or_empty")
            continue
        text = html_to_text(raw_html)
        if text.startswith("[flagged]") or text.startswith("[dead]"):
            reject("flagged_or_dead")
            continue
        fp = (month, re.sub(r"\W", "", text.lower())[:400])
        if fp in seen_text:
            reject("duplicate_text_same_month", f"same as post {seen_text[fp]}")
            continue
        seen_text[fp] = c["id"]

        first_line = text.split("\n", 1)[0].strip()
        parts = split_header(first_line)
        if len(parts) >= 3:
            header_format = "pipe"
        elif len(parts) == 2:
            header_format = "pipe_partial"
            issues["header:only_one_pipe"] += 1
        else:
            # no pipes: try "Company - Role - Location" or "Company (…) is hiring"
            dash = [p.strip() for p in re.split(r"\s+[-–—]\s+", first_line) if p.strip()]
            if len(dash) >= 2:
                parts, header_format = dash, "dash"
            else:
                parts, header_format = [first_line], "freeform"
            issues["header:no_pipe_" + header_format] += 1

        if SEEKER_TEMPLATE.search(text):
            reject("job_seeker_not_employer", first_line[:120])   # "Location: / Remote: / Willing to relocate:"
            continue
        if re.search(r"position (has been |is )?filled|no longer hiring|\[closed\]|^\W*closed\W", first_line, re.I):
            reject("position_filled_or_closed", first_line[:120])
            continue
        if header_format == "freeform" and JOB_SEEKER.search(first_line) \
                and SEEKER_CUE.search(text[:300]) and not EMPLOYER_CUE.search(text[:300]):
            reject("job_seeker_not_employer", first_line[:120])
            continue
        if header_format == "freeform" and len(text) < 200 and not ROLE_WORDS.search(text):
            reject("not_a_job_post", text[:120])   # meta comments, questions to the thread
            continue

        if header_format != "freeform":
            parts = pick_company(parts, issues)
        company_raw = parts[0][:150]
        if URL_RE.fullmatch(parts[0]) and len(parts) > 1 and not ROLE_WORDS.search(parts[1]) \
                and not LOC_HINT.search(parts[1]):
            company_raw = parts[1][:150]          # "https://center.app | Center Pixel, Inc | ..."
            issues["company:url_first_header"] += 1
        if header_format == "freeform":
            company_raw = re.split(r"\s+(is|are)\s+hiring|[,:.(]", first_line, 1)[0][:80]
        company, company_key = clean_company(company_raw)
        if not company_key:
            reject("no_company_name", first_line[:120])
            continue
        company_flag = None
        if len(company) > 50 or len(company.split()) > 6:
            company_flag = "sentence_not_name"
        elif (company_key in GENERIC_COMPANY or company_key.startswith(("stealth", "seeking"))
              or (company_key.endswith("startup") and len(company.split()) <= 4)):
            company_flag = "generic_or_anonymous"
        elif NOT_A_NAME.search(company) or ENDS_WITH_ROLE.search(company):
            company_flag = "role_or_location_not_name"
        if company_flag:
            issues["company:" + company_flag] += 1
        if company != company_raw.strip():
            issues["company:normalized"] += 1
        if YC_TAG.search(company_raw):
            issues["company:yc_tag_removed"] += 1

        role, loc, etype = classify_parts(parts)
        multi_hdr = [p for p in parts[1:] if MULTI_ROLE.search(p)]
        role = [p for p in role if p not in multi_hdr]
        loc = [p for p in loc if p not in multi_hdr]
        role_source = "header" if role else None
        if not role:
            # fall back to short body lines that read like job titles
            body_roles = [ln.strip(" -*•·\t") for ln in text.split("\n")[1:]
                          if 4 < len(ln.strip()) <= 90 and BODY_ROLE.search(ln)
                          and len(ln.split()) <= 12 and not ln.strip().endswith(":")
                          and not BODY_NOT_TITLE.search(ln)
                          and not URL_RE.fullmatch(ln.strip())][:5]
            if body_roles:
                role, role_source = body_roles, "body"
                issues["role:taken_from_body"] += 1
            elif multi_hdr:
                role_source = "multiple_unspecified"
                issues["role:multiple_unspecified"] += 1
        role_txt = " / ".join(role) or None
        loc_txt = " / ".join(loc) or None
        if not role_txt:
            issues["missing:role"] += 1
        if not loc_txt:
            issues["missing:location"] += 1

        hdr = first_line.lower()
        work_mode = ("hybrid" if "hybrid" in hdr else
                     "remote" if re.search(r"\bremote\b", hdr) else
                     "onsite" if re.search(r"on[- ]?site|onsite|in[- ]office", hdr) else
                     "remote" if re.search(r"\bremote\b", text, re.I) else None)
        if work_mode is None:
            issues["missing:work_mode"] += 1
        emp = " ".join(etype).lower() + " " + hdr
        employment_type = ("intern" if re.search(r"intern", emp) else
                           "contract" if re.search(r"contract|freelance", emp) else
                           "part_time" if re.search(r"part[- ]?time", emp) else
                           "full_time" if re.search(r"full[- ]?time|\bft\b|permanent", emp) else None)
        visa = bool(re.search(r"\bvisa\b|sponsor", text, re.I))
        no_visa = bool(re.search(r"no visa|not (able to )?sponsor|cannot sponsor|can't sponsor|"
                                 r"unable to sponsor|without sponsorship", text, re.I))

        sal = parse_salary(first_line) or parse_salary(text)
        sal_cols = dict(salary_min=None, salary_max=None, salary_currency=None,
                        salary_period=None, salary_annual_min=None,
                        salary_annual_max=None, salary_flag=None)
        if sal:
            lo, hi, cur, per, alo, ahi, flag = sal
            if flag:
                issues["salary:" + flag] += 1
                sal_cols["salary_flag"] = flag
            else:
                sal_cols.update(salary_min=round(lo), salary_max=round(hi),
                                salary_currency=cur, salary_period=per,
                                salary_annual_min=round(alo), salary_annual_max=round(ahi))
                issues["salary:parsed"] += 1
                if per != "year":
                    issues["salary:annualized_from_" + per] += 1
                if cur != "USD":
                    issues["salary:non_usd"] += 1
        else:
            issues["missing:salary"] += 1

        is_ai_role = bool(role_txt and AI_ROLE_RE.search(role_txt))
        ai_mentioned = bool(AI_TEXT_RE.search(text))
        ai_category = ("ai_role" if is_ai_role else
                       "ai_adjacent" if ai_mentioned else "non_ai")

        created = datetime.fromtimestamp(c["created_at_i"], tz=timezone.utc)
        accepted.append({
            **base,
            "author": c["author"],
            "posted_at": created.strftime("%Y-%m-%d %H:%M:%S+00"),
            "company_raw": company_raw.strip(),
            "company_name": company,
            "company_key": company_key,
            "company_flag": company_flag,
            "role_title": role_txt,
            "role_source": role_source,
            "location_raw": loc_txt,
            "work_mode": work_mode,
            "employment_type": employment_type,
            "mentions_visa": visa and not no_visa,
            "no_visa_stated": no_visa,
            **sal_cols,
            "is_ai_role": is_ai_role,
            "ai_mentioned": ai_mentioned,
            "ai_category": ai_category,
            "header_format": header_format,
            "n_replies": len(c.get("children", [])),
            "text_length": len(text),
            "description": text,
        })
        for skill, rx in SKILL_RE.items():
            if rx.search(text):
                skill_rows.append({"post_id": c["id"], "skill": skill,
                                   "skill_category": SKILLS[skill][0]})

    # repeated posters: same company several posts in one month (kept, flagged)
    per_month = Counter((r["thread_month"], r["company_key"]) for r in accepted)
    multi = {k for k, n in per_month.items() if n > 1}
    for r in accepted:
        r["company_month_posts"] = per_month[(r["thread_month"], r["company_key"])]
    issues["company:multiple_posts_same_month(groups)"] = len(multi)
    months_per_company = Counter(k for _, k in per_month)
    issues["company:distinct"] = len(months_per_company)
    issues["company:posted_in_6plus_months"] = sum(1 for n in months_per_company.values() if n >= 6)

    # ----- reconciliation (critical)
    if len(accepted) + len(rejected) != len(raw_posts):
        raise SystemExit(f"CRITICAL: raw {len(raw_posts)} != accepted {len(accepted)} "
                         f"+ rejected {len(rejected)}")

    # ----- write outputs
    def write(path, rows, cols):
        with open(path, "w", newline="", encoding="utf-8") as fh:
            w = csv.DictWriter(fh, fieldnames=cols)
            w.writeheader()
            for r in rows:
                w.writerow({k: ("" if r.get(k) is None else r[k]) for k in cols})

    post_cols = list(accepted[0].keys())
    write(STG / "hn_postings.csv", accepted, post_cols)
    write(STG / "hn_posting_skills.csv", skill_rows, ["post_id", "skill", "skill_category"])
    write(STG / "hn_rejected.csv", rejected,
          ["post_id", "thread_month", "story_id", "reason", "detail", "raw_text"])

    write(STG / "hn_counts.csv",
          [{"raw_posts": len(raw_posts), "accepted": len(accepted),
            "rejected": len(rejected), "skill_rows": len(skill_rows)}],
          ["raw_posts", "accepted", "rejected", "skill_rows"])

    # ----- quality log
    n = len(accepted)
    ai_by_cat = Counter(r["ai_category"] for r in accepted)
    hdr_fmt = Counter(r["header_format"] for r in accepted)
    lines = [
        "# HN 'Who is hiring?' - data quality log",
        f"Generated {datetime.now(timezone.utc):%Y-%m-%d %H:%M UTC} by flatten_hn.py\n",
        "## Row reconciliation",
        f"- Raw top-level posts: **{len(raw_posts)}** across {len(manifest)} monthly threads "
        f"({manifest[0]['month']} to {manifest[-1]['month']})",
        f"- Accepted: **{n}** | Rejected: **{len(rejected)}** | check raw = accepted + rejected: PASS",
        f"- Skill rows (bridge table): {len(skill_rows)}",
        f"- Nested replies under posts (not job posts, not flattened): "
        f"{sum(len(c.get('children', [])) for _, _, c in raw_posts)}\n",
        "## Header format (first line of post)",
        *[f"- {k}: {v} ({v/n:.1%})" for k, v in hdr_fmt.most_common()],
        "\n## AI classification",
        *[f"- {k}: {v} ({v/n:.1%})" for k, v in ai_by_cat.most_common()],
        "- ai_role = AI term in the parsed role title; ai_adjacent = AI term only elsewhere in text\n",
        "## All issue counters",
        "| issue | count | % of accepted | handling |",
        "|---|---|---|---|",
    ]
    handling = {
        "rejected:deleted_or_empty": "excluded (no content)",
        "rejected:flagged_or_dead": "excluded (moderated by HN)",
        "rejected:duplicate_text_same_month": "excluded, first occurrence kept",
        "rejected:not_a_job_post": "excluded (meta comment)",
        "rejected:position_filled_or_closed": "excluded (poster marked it filled/closed)",
        "rejected:job_seeker_not_employer": "excluded (candidate posted in hiring thread)",
        "rejected:no_company_name": "excluded",
        "header:only_one_pipe": "parsed best-effort",
        "header:no_pipe_dash": "split on dashes instead",
        "header:no_pipe_freeform": "company from text before 'is hiring'/punctuation",
        "company:normalized": "YC tags, suffixes, domains stripped; raw kept",
        "company:url_first_header": "header began with a URL; next segment used as company",
        "company:split_company_dash_role": "'Company - Role' in one field; left side used as company",
        "company:role_first_header": "header began with the role; second field used as company",
        "company:role_or_location_not_name": "kept, company_flag set; excluded from joins",
        "company:yc_tag_removed": "removed from name",
        "company:multiple_posts_same_month(groups)": "kept, count stored in company_month_posts",
        "company:sentence_not_name": "kept, company_flag set; excluded from joins",
        "company:generic_or_anonymous": "kept, company_flag set; excluded from joins",
        "missing:role": "left NULL",
        "role:taken_from_body": "short title-like body lines used; role_source='body'",
        "role:multiple_unspecified": "'Multiple roles' with no titles; role NULL",
        "missing:location": "left NULL",
        "missing:work_mode": "left NULL",
        "missing:salary": "left NULL (not imputed)",
        "salary:implausible_amount": "salary set NULL, flag kept",
        "salary:min_gt_max": "salary set NULL, flag kept",
        "salary:non_usd": "kept with currency; not converted",
    }
    for k, v in sorted(issues.items()):
        h = handling.get(k, "annualized: month x12, hour x2080" if "annualized" in k else "")
        lines.append(f"| {k} | {v} | {v/n:.1%} | {h} |")
    (QLOG / "hn_quality_log.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

    print(f"raw {len(raw_posts)} -> accepted {n} + rejected {len(rejected)}; "
          f"{len(skill_rows)} skill rows")
    print("AI categories:", dict(ai_by_cat))
    print("wrote staging/*.csv and quality/hn_quality_log.md")


if __name__ == "__main__":
    main()
