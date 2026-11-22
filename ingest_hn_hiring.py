"""
Ingest Hacker News "Ask HN: Who is hiring?" threads (raw layer).

Source:  Algolia HN Search API  https://hn.algolia.com/api  (public, no key)
Output:  raw/hn_hiring/<YYYY-MM>_<story_id>.json   -- one untouched API response per thread
         raw/hn_hiring/manifest.json              -- what was fetched, when, and comment counts
Optional: --mongo loads each top-level comment as one document into MongoDB
          (db: ai_jobs, collection: hn_hiring_raw), unmodified except for 3 lineage fields.

Usage:
    python ingest_hn_hiring.py --start 2025-01 --end 2026-11
    python ingest_hn_hiring.py --start 2025-01 --end 2026-11 --mongo mongodb://localhost:27017
"""
import argparse
import json
import re
import sys
import time
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

API = "https://hn.algolia.com/api/v1"
TITLE_RE = re.compile(r"^Ask HN: Who is hiring\? \((\w+) (\d{4})\)$")
MONTHS = {m: i for i, m in enumerate(
    ["January", "February", "March", "April", "May", "June", "July",
     "August", "September", "October", "November", "December"], start=1)}


def get_json(url, retries=3):
    for attempt in range(1, retries + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "heinz-95815-team2"})
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.load(r)
        except Exception as e:  # network hiccup -> retry, then fail loudly
            if attempt == retries:
                raise RuntimeError(f"Failed after {retries} tries: {url}") from e
            time.sleep(2 * attempt)


def list_threads():
    """Return {'YYYY-MM': story_id} for every 'Who is hiring?' thread by user whoishiring."""
    threads, page = {}, 0
    while True:
        q = urllib.parse.urlencode({"tags": "story,author_whoishiring",
                                    "hitsPerPage": 100, "page": page})
        data = get_json(f"{API}/search_by_date?{q}")
        for hit in data["hits"]:
            m = TITLE_RE.match(hit.get("title") or "")
            if m:  # skips "Who wants to be hired?" and "Freelancer?" threads
                key = f"{m.group(2)}-{MONTHS[m.group(1)]:02d}"
                threads[key] = int(hit["objectID"])
        page += 1
        if page >= data["nbPages"]:
            return threads


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--start", required=True, help="YYYY-MM")
    ap.add_argument("--end", required=True, help="YYYY-MM")
    ap.add_argument("--out", default="raw/hn_hiring")
    ap.add_argument("--mongo", help="MongoDB URI (optional)")
    args = ap.parse_args()

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    threads = {k: v for k, v in list_threads().items() if args.start <= k <= args.end}
    if not threads:
        sys.exit("No threads found in that range - check --start/--end.")

    coll = None
    if args.mongo:
        from pymongo import MongoClient  # pip install pymongo
        coll = MongoClient(args.mongo)["ai_jobs"]["hn_hiring_raw"]
        coll.create_index("id", unique=True)

    manifest = []
    for month, story_id in sorted(threads.items()):
        # /items/<id> returns the whole thread as one nested JSON tree (children -> children ...)
        tree = get_json(f"{API}/items/{story_id}")
        path = out / f"{month}_{story_id}.json"
        path.write_text(json.dumps(tree, ensure_ascii=False), encoding="utf-8")

        top = tree.get("children", [])  # top-level comments = job posts (+ some noise)
        fetched_at = datetime.now(timezone.utc).isoformat()
        manifest.append({"month": month, "story_id": story_id, "file": path.name,
                         "top_level_comments": len(top), "fetched_at": fetched_at})
        print(f"{month}: story {story_id}, {len(top)} top-level comments")

        if coll is not None:
            for c in top:
                doc = dict(c)  # keep nested replies as-is; nothing dropped at the raw stage
                doc.update({"_thread_month": month, "_story_id": story_id,
                            "_fetched_at": fetched_at})
                coll.replace_one({"id": c["id"]}, doc, upsert=True)
            n = coll.count_documents({"_story_id": story_id})
            if n != len(top):  # critical check: fail clearly if load is incomplete
                raise RuntimeError(f"{month}: loaded {n} docs, expected {len(top)}")

        time.sleep(1)  # be polite to the API

    (out / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print(f"Done: {len(manifest)} threads, "
          f"{sum(m['top_level_comments'] for m in manifest)} top-level comments.")


if __name__ == "__main__":
    main()
