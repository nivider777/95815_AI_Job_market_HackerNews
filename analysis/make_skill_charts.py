"""
Charts for Question 1 (skills by role, and change 2025 -> 2026).

Input : exports/hn_skills_by_role.csv, exports/hn_skill_trend.csv   (from sql/hn_07_skills_analysis.sql)
Output: charts/q1_skills_by_role_heatmap.png
        charts/q1_ai_role_skill_change.png

Run from the repository root:  python analysis/make_skill_charts.py
Needs only matplotlib (plus the standard csv module).
"""
import csv
from collections import defaultdict
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.colors import LinearSegmentedColormap

OUT = Path("charts")
OUT.mkdir(exist_ok=True)

# ---- colors (one-hue blue ramp; validated as an ordinal pair for the dumbbell) ----
TEXT, TEXT_2, GRID = "#191919", "#666666", "#e6e6e6"
BLUE_RAMP = ["#f4f9ff", "#cce3fd", "#9dc8f7", "#6aabf1", "#338ced", "#2370cd", "#1757ac", "#0e3d7e"]
Y2025, Y2026 = "#84b9f3", "#1757ac"
plt.rcParams.update({"font.family": "DejaVu Sans", "font.size": 10, "text.color": TEXT,
                     "axes.labelcolor": TEXT_2, "xtick.color": TEXT_2, "ytick.color": TEXT})

FAMILY_LABEL = {
    "ml_ai_engineer": "ML / AI engineer", "data_science_analytics": "Data science & analytics",
    "data_engineer": "Data engineer", "backend": "Backend", "full_stack": "Full-stack",
    "frontend": "Frontend", "mobile": "Mobile", "devops_infra_security": "DevOps, infra & security",
    "embedded_hardware": "Embedded & hardware", "software_general": "Software engineer (general)",
}
FAMILY_ORDER = ["ml_ai_engineer", "data_science_analytics", "data_engineer", "backend", "full_stack",
                "frontend", "mobile", "devops_infra_security", "embedded_hardware", "software_general"]
SKILL_ORDER = ["Python", "LLM", "AI Agents", "PyTorch", "RAG", "Fine-tuning",      # AI / ML
               "SQL", "dbt", "Airflow", "Spark",                                     # data
               "PostgreSQL", "Go", "Rust",                                           # backend / systems
               "TypeScript", "React", "Next.js", "React Native", "Swift",            # web / mobile
               "AWS", "Kubernetes", "Terraform"]                                     # cloud / infra

# ---------------------------------------------------------------- chart 1: heatmap
by_role = {}
n_family = {}
with open("exports/hn_skills_by_role.csv", newline="", encoding="utf-8") as fh:
    for r in csv.DictReader(fh):
        by_role[(r["role_family"], r["skill"])] = float(r["pct_posts"])
        n_family[r["role_family"]] = int(r["n_posts_family"])

grid = [[by_role[(f, s)] for s in SKILL_ORDER] for f in FAMILY_ORDER]
cmap = LinearSegmentedColormap.from_list("blue", BLUE_RAMP)

fig, ax = plt.subplots(figsize=(13, 6.2))
im = ax.imshow(grid, cmap=cmap, vmin=0, vmax=50, aspect="auto")
ax.set_xticks(range(len(SKILL_ORDER)), SKILL_ORDER, rotation=40, ha="right")
ax.set_yticks(range(len(FAMILY_ORDER)),
              [f"{FAMILY_LABEL[f]}  (n={n_family[f]:,})" for f in FAMILY_ORDER])
ax.tick_params(length=0)
for spine in ax.spines.values():
    spine.set_visible(False)
# 2px surface gaps between cells
ax.set_xticks([x - 0.5 for x in range(1, len(SKILL_ORDER))], minor=True)
ax.set_yticks([y - 0.5 for y in range(1, len(FAMILY_ORDER))], minor=True)
ax.grid(which="minor", color="white", linewidth=2)
ax.tick_params(which="minor", length=0)
# value labels only where a skill is common enough to matter (>= 10%)
for i, row in enumerate(grid):
    for j, v in enumerate(row):
        if v >= 10:
            ax.text(j, i, f"{v:.0f}", ha="center", va="center", fontsize=8.5,
                    color="white" if v >= 28 else TEXT)
# category brackets above the columns
groups = [("AI / ML", 0, 5), ("Data", 6, 9), ("Backend & systems", 10, 12),
          ("Web & mobile", 13, 17), ("Cloud & infra", 18, 20)]
for name, a, b in groups:
    ax.annotate("", xy=(a - 0.4, -0.75), xytext=(b + 0.4, -0.75), xycoords="data",
                arrowprops=dict(arrowstyle="-", color=TEXT_2, lw=1), annotation_clip=False)
    ax.text((a + b) / 2, -0.95, name, ha="center", va="bottom", fontsize=9, color=TEXT_2,
            clip_on=False)
cb = fig.colorbar(im, ax=ax, fraction=0.025, pad=0.01)
cb.set_label("% of the role's job posts that name the skill", color=TEXT_2)
cb.outline.set_visible(False)
ax.set_title("Each role family has its own skill signature\n", loc="left", fontsize=14,
             fontweight="bold", pad=18)
fig.text(0.01, 0.015, "Source: Hacker News \"Who is hiring?\" threads, Jan 2025 – Nov 2026 (7,056 posts). "
         "Role = first role in the post title; families with 70+ posts shown. Labels shown for values ≥ 10%.",
         fontsize=8, color=TEXT_2)
fig.tight_layout(rect=(0, 0.03, 1, 1))
fig.savefig(OUT / "q1_skills_by_role_heatmap.png", dpi=200, facecolor="white")
plt.close(fig)

# ---------------------------------------------------------------- chart 2: dumbbell
trend = defaultdict(dict)
n_year = {}
with open("exports/hn_skill_trend.csv", newline="", encoding="utf-8") as fh:
    for r in csv.DictReader(fh):
        if r["population"] == "ai_roles":
            trend[r["skill"]][int(r["post_year"])] = float(r["pct_posts"])
            n_year[int(r["post_year"])] = int(r["n_posts"])

rows = [(s, v[2025], v[2026]) for s, v in trend.items() if max(v[2025], v[2026]) >= 5]
rows.sort(key=lambda t: t[2] - t[1])                  # biggest rise ends up on top
fig, ax = plt.subplots(figsize=(9, 0.42 * len(rows) + 1.6))
for i, (s, a, b) in enumerate(rows):
    ax.plot([a, b], [i, i], color=GRID if abs(b - a) < 2 else "#b6d5f8", lw=2, zorder=1, solid_capstyle="round")
    ax.scatter([a], [i], s=70, color=Y2025, zorder=2, edgecolor="white", linewidth=2)
    ax.scatter([b], [i], s=70, color=Y2026, zorder=3, edgecolor="white", linewidth=2)
    if abs(b - a) >= 3:                                # label only the real movers
        ax.text(max(a, b) + 0.9, i, f"{b - a:+.1f} pts", va="center", fontsize=9, color=TEXT)
ax.set_yticks(range(len(rows)), [r[0] for r in rows])
ax.set_xlim(0, max(max(r[1], r[2]) for r in rows) + 7)
ax.set_xlabel("% of AI-role posts that name the skill")
ax.grid(axis="x", color=GRID, lw=1)
ax.set_axisbelow(True)
for side in ("top", "right", "left"):
    ax.spines[side].set_visible(False)
ax.spines["bottom"].set_color(GRID)
ax.tick_params(axis="y", length=0)
ax.scatter([], [], s=70, color=Y2025, label=f"2025 ({n_year[2025]} AI-role posts)")
ax.scatter([], [], s=70, color=Y2026, label=f"2026, Jan–Nov ({n_year[2026]} AI-role posts)")
ax.legend(loc="lower left", bbox_to_anchor=(0, 1.0), ncol=2, frameon=False, handletextpad=0.3,
          borderaxespad=0.2)
ax.set_title("In AI roles, agents and RAG are rising; general LLM mentions are flat",
             loc="left", fontsize=13, fontweight="bold", pad=30)
fig.text(0.01, 0.01, "Source: Hacker News \"Who is hiring?\" threads. AI role = AI/ML term in the role title. "
         "Skills named in at least 5% of AI-role posts in either year.", fontsize=8, color=TEXT_2)
fig.tight_layout(rect=(0, 0.03, 1, 1))
fig.savefig(OUT / "q1_ai_role_skill_change.png", dpi=200, facecolor="white")
plt.close(fig)
print("wrote charts/q1_skills_by_role_heatmap.png and charts/q1_ai_role_skill_change.png")
