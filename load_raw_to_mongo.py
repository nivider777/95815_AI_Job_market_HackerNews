"""
Load the raw HN threads already on disk into MongoDB (no re-download, so the data stays
identical to what the rest of the pipeline used).

Input : raw/hn_hiring/<YYYY-MM>_<story_id>.json + manifest.json   (from ingest_hn_hiring.py)
Output: MongoDB database ai_jobs, collection hn_hiring_raw - one document per top-level post,
        unmodified except for 3 lineage fields (_thread_month, _story_id, _fetched_at).

Run from the repository root:
    pip install pymongo
    python load_raw_to_mongo.py --mongo mongodb://localhost:27017

Rerunnable: documents are upserted by post id. Stops with an error if any month's document
count differs from the manifest.
"""
import argparse
import json
import sys
from pathlib import Path

from pymongo import MongoClient

RAW = Path("raw/hn_hiring")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mongo", default="mongodb://localhost:27017", help="MongoDB URI")
    args = ap.parse_args()

    manifest = json.loads((RAW / "manifest.json").read_text(encoding="utf-8"))
    coll = MongoClient(args.mongo, serverSelectionTimeoutMS=5000)["ai_jobs"]["hn_hiring_raw"]
    coll.create_index("id", unique=True)

    total = 0
    for m in manifest:
        tree = json.loads((RAW / m["file"]).read_text(encoding="utf-8"))
        top = tree.get("children", [])
        if len(top) != m["top_level_comments"]:
            sys.exit(f"{m['file']}: file has {len(top)} posts, manifest says {m['top_level_comments']}")
        for c in top:
            doc = dict(c)   # nested replies kept as-is
            doc.update({"_thread_month": m["month"], "_story_id": m["story_id"],
                        "_fetched_at": m["fetched_at"]})
            coll.replace_one({"id": c["id"]}, doc, upsert=True)
        n = coll.count_documents({"_story_id": m["story_id"]})
        if n != len(top):
            sys.exit(f"{m['month']}: MongoDB has {n} documents, expected {len(top)}")
        total += n
        print(f"{m['month']}: {n} documents")

    if coll.count_documents({}) != total:
        sys.exit(f"collection has {coll.count_documents({})} documents, expected {total}")
    print(f"Done: {total} documents in ai_jobs.hn_hiring_raw (matches manifest).")


if __name__ == "__main__":
    main()
