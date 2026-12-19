"""Figures for the final presentation and report (simplified: one message per figure).

Run:  python make_figures.py
Writes <name>.svg and <name>.png (300 dpi) next to this script.

The figures carry no titles, notes or annotations: the caption and the text in report.md /
presentation.md explain them (and hold the details that used to be drawn in).

Every number is a board measurement (AXI Timer, 1 tick = 1 CPU cycle at 100 MHz) from
results/2026-12-11_small-size-fixes_juliet.md ("Final benchmark reference", NO_JULIET builds),
results/2026-12-11_workloads.md, results/2026-12-07_retag-lfsr.md (the "before" of the
small-size fixes), or the Vivado reports of the final build (PROGRESS.md note 6).
Estimates are marked in the figure itself (hatched bar, hollow markers).

Colors follow the slides (Dec 16 deck): text #191919 / #666666 / #a8a8a8, accent gold #8e6f3e,
panel beige #f3f1ec, rules #e6e6e6. Emphasis form: the final design (HW+retag+LFSR) is gold, SW is
dark gray, the other HW points are mid gray, "no check" and other context are light gray.
Checked with the dataviz skill's validate_palette.js: gold vs #3f3f3f and vs #a8a8a8 pass CVD and
normal vision (dE >= 18); #666666 is too close to the gold (dE 9) so it is not used for marks.
The light grays are under 3:1 on white, so their values are direct-labeled.
"""

import os
import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Patch
from matplotlib.lines import Line2D

OUT = os.path.dirname(os.path.abspath(__file__))

INK, INK_2, GRID, CONTEXT, CONTEXT_2 = "#191919", "#666666", "#e6e6e6", "#cfcfcf", "#a8a8a8"
GOLD, SW_GRAY, PANEL = "#8e6f3e", "#3f3f3f", "#f3f1ec"

# design points (labels = the UART mode labels of tag_mode.h)
DPS = ["SW", "HW", "HW+LFSR", "HW+retag", "HW+retag+LFSR"]
COL = {"SW": SW_GRAY, "HW": CONTEXT_2, "HW+LFSR": CONTEXT_2,
       "HW+retag": CONTEXT_2, "HW+retag+LFSR": GOLD}
MARK = {"SW": "o", "HW": "s", "HW+LFSR": "D", "HW+retag": "^", "HW+retag+LFSR": "v"}
FULL = "HW+retag+LFSR"

plt.rcParams.update({
    "font.family": ["Arial", "DejaVu Sans"],
    "font.size": 10,
    "text.color": INK,
    "axes.edgecolor": CONTEXT_2,
    "axes.labelcolor": INK_2,
    "xtick.color": INK_2,
    "ytick.color": INK_2,
    "axes.linewidth": 0.6,
    "savefig.facecolor": "white",
    "svg.fonttype": "none",          # keep text as text in the SVGs (easy to edit)
})


def clean(ax, grid_axis="x"):
    for side in ("top", "right"):
        ax.spines[side].set_visible(False)
    ax.grid(axis=grid_axis, color=GRID, linewidth=0.6)
    ax.set_axisbelow(True)
    ax.tick_params(length=0)


def save(fig, name):
    for ext in ("svg", "png"):
        fig.savefig(os.path.join(OUT, f"{name}.{ext}"), dpi=300, bbox_inches="tight")
    plt.close(fig)
    print("wrote", name)


# ----------------------------------------------------------------- data (board, cycles)
SIZES = [16, 64, 256, 1024]
ALLOC_NEW = {"SW": [150, 182, 365, 1070], "HW": [221, 361, 920, 3155],
             "HW+LFSR": [195, 334, 893, 3129], "HW+retag": [204, 205, 213, 241],
             FULL: [177, 178, 186, 214]}
FREE_1KB = {"SW": 907, "HW": 3197, "HW+LFSR": 3197, "HW+retag": 335, FULL: 334}
TREES = {"SW unchecked": 95_939_347, "SW checked": 144_711_662,          # SW: unchecked / checked
         "HW": (111_807_666, 109_369_068), "HW+LFSR": (108_518_772, 106_062_476),   # HW: on / off
         "HW+retag": (110_815_439, 108_183_253), FULL: (107_532_997, 104_903_594)}
JPEG = {"SW unchecked": 82_258_425,
        "HW": (85_151_125, 82_498_445), "HW+LFSR": (85_149_624, 82_494_900),
        "HW+retag": (84_972_582, 82_149_991), FULL: (84_976_549, 82_153_802)}
SW_CHECK_CYC = 46.3   # one SW check, measured on trees: 48.77 M cycles / 1,054,072 checks


def jpeg_sw_estimate():
    """SW checked >= SW unchecked + N x 46.3, N = (on - off) / 2 (a lower bound on the heap
    accesses). Uses the smallest N of the four HW builds (HW: 1.33 M), so the bound is conservative."""
    n = min((JPEG[dp][0] - JPEG[dp][1]) / 2 for dp in DPS[1:])
    return JPEG["SW unchecked"] + n * SW_CHECK_CYC


# ----------------------------------------------------------------- 1. per-access cost
def fig_access_cost():
    groups = ["load", "store"]
    bars = [("no check", [54, 37], CONTEXT), ("SW check", [101, 85], COL["SW"]),
            ("HW check", [56, 39], GOLD)]
    fig, ax = plt.subplots(figsize=(4.6, 2.8))
    w = 0.26
    for k, (label, vals, color) in enumerate(bars):
        xs = [g + (k - 1) * w for g in range(len(groups))]
        ax.bar(xs, vals, width=w * 0.92, color=color, label=label, linewidth=0)
        for x, v in zip(xs, vals):
            ax.text(x, v + 2, str(v), ha="center", va="bottom", fontsize=9)
    ax.set_xticks(range(len(groups)), groups)
    ax.set_ylabel("CPU cycles per 4-byte heap access")
    ax.set_ylim(0, 118)
    clean(ax, grid_axis="y")
    ax.legend(frameon=False, ncol=3, loc="upper center", bbox_to_anchor=(0.5, 1.13), fontsize=9)
    save(fig, "fig_access_cost")


# ----------------------------------------------------------------- 2. allocator DSE
def fig_alloc_dse():
    # Only alloc (new chunk) and three design points. +LFSR and +retag alone sit within
    # 27 cycles of the line next to them; reuse/free behave the same way (Table III).
    show = ["SW", "HW", FULL]
    label = {"SW": "SW", "HW": "HW check (tag window)", FULL: "HW+retag+LFSR"}
    fig, ax = plt.subplots(figsize=(4.8, 3.0))
    for dp in show:
        ax.plot(SIZES, ALLOC_NEW[dp], color=COL[dp], marker=MARK[dp], markersize=5, linewidth=2,
                markeredgecolor="white", markeredgewidth=0.6)
        ax.text(1024 * 1.15, ALLOC_NEW[dp][-1], f"{label[dp]}  {ALLOC_NEW[dp][-1]:,}",
                va="center", fontsize=9)
    ax.set_xscale("log", base=2)
    ax.set_xticks(SIZES, [f"{s} B" for s in SIZES])
    ax.set_xlim(12, 1400)
    ax.set_ylim(0, 3400)
    ax.set_xlabel("object size")
    ax.set_ylabel("cycles per malloc (new chunk)")
    clean(ax, grid_axis="y")
    save(fig, "fig_alloc_dse")


# ----------------------------------------------------------------- 3. small-size fixes
def fig_small_fixes():
    rows = [("alloc new, 16 B", 319, 177), ("alloc new, 1 KB", 356, 214),
            ("alloc reuse, 16 B", 277, 216), ("free, 16 B", 322, 262)]
    fig, ax = plt.subplots(figsize=(4.8, 2.4))
    c = COL[FULL]
    for i, (name, before, after) in enumerate(rows):
        ax.plot([after, before], [i, i], color=CONTEXT, linewidth=2.5, zorder=1)
        ax.scatter([before], [i], color="white", edgecolor=c, s=50, zorder=2, linewidth=1.5)
        ax.scatter([after], [i], color=c, s=50, zorder=3)
        ax.text(before + 10, i, f"{before} → {after}", va="center", fontsize=9)
    ax.set_yticks(range(len(rows)), [r[0] for r in rows])
    ax.invert_yaxis()
    ax.set_xlim(150, 430)
    ax.set_xlabel("CPU cycles per call (HW+retag+LFSR)")
    clean(ax)
    ax.legend(handles=[
        Line2D([], [], marker="o", color="white", markeredgecolor=c, markersize=7, linestyle="", label="Dec 7"),
        Line2D([], [], marker="o", color=c, markersize=7, linestyle="", label="after the 3 fixes")],
        frameon=False, fontsize=9, ncol=2, loc="upper center", bbox_to_anchor=(0.45, 1.2))
    save(fig, "fig_small_fixes")


# ----------------------------------------------------------------- 4. workloads
def fig_workloads():
    # Overhead vs SW unchecked, SW checking vs the full HW design. JPEG SW = estimate (hatched).
    sw = [TREES["SW checked"] / TREES["SW unchecked"] - 1, jpeg_sw_estimate() / JPEG["SW unchecked"] - 1]
    hw = [TREES[FULL][0] / TREES["SW unchecked"] - 1, JPEG[FULL][0] / JPEG["SW unchecked"] - 1]
    fig, ax = plt.subplots(figsize=(4.6, 2.8))
    w = 0.36
    for g in range(2):
        est = g == 1
        ax.bar(g - w / 2, sw[g] * 100, width=w * 0.92, color="white" if est else COL["SW"],
               edgecolor=COL["SW"], hatch="////" if est else None, linewidth=1.0 if est else 0)
        ax.bar(g + w / 2, hw[g] * 100, width=w * 0.92, color=COL[FULL], linewidth=0)
        ax.text(g - w / 2, sw[g] * 100 + 2, (f"≥ +{sw[g] * 100:.0f}% (est.)" if est else f"+{sw[g] * 100:.1f}%"),
                ha="center", fontsize=9)
        ax.text(g + w / 2, hw[g] * 100 + 2, f"+{hw[g] * 100:.1f}%", ha="center", fontsize=9)
    ax.set_xticks([0, 1], ["binary trees", "JPEG decoder"])
    ax.set_ylabel("run-time overhead vs no checks (%)")
    ax.set_ylim(0, 95)
    clean(ax, grid_axis="y")
    ax.legend(handles=[Patch(color=COL["SW"], label="SW checking"), Patch(color=COL[FULL], label="HW+retag+LFSR")],
              frameon=False, ncol=2, loc="upper center", bbox_to_anchor=(0.5, 1.13), fontsize=9)
    save(fig, "fig_workloads")


# ----------------------------------------------------------------- 5. overhead per design point (backup)
def fig_overhead_dp():
    fig, axes = plt.subplots(1, 2, figsize=(7.0, 2.4), sharey=True)
    for ax, (name, data) in zip(axes, (("binary trees", TREES), ("JPEG decoder", JPEG))):
        base = data["SW unchecked"]
        for i, dp in enumerate(DPS):
            est = dp == "SW" and data is JPEG
            if dp == "SW":
                val = (jpeg_sw_estimate() if est else data["SW checked"]) / base - 1
            else:
                val = data[dp][0] / base - 1
            ax.barh(i, val * 100, height=0.66, color="white" if est else COL[dp], edgecolor=COL[dp],
                    hatch="////" if est else None, linewidth=0.8 if est else 0)
            ax.text(val * 100 + 1.5, i, ("≥ " if est else "") + f"{val * 100:.1f}%", va="center", fontsize=9)
        ax.set_title(name, loc="left", fontsize=10)
        ax.set_xlim(0, 100)
        clean(ax)
    axes[0].set_yticks(range(len(DPS)), ["SW (checked)"] + DPS[1:])
    axes[0].invert_yaxis()
    fig.supxlabel("run-time overhead vs no checks (%)", fontsize=10, color=INK_2)
    fig.tight_layout()
    save(fig, "fig_overhead_dp")


# ----------------------------------------------------------------- 6. Juliet detection
def fig_juliet():
    rows = [("SW, checks in user code", 12), ("SW, + checks before library calls", 26), ("HW (all four)", 26)]
    colors = [COL["SW"], COL["SW"], COL[FULL]]
    fig, ax = plt.subplots(figsize=(4.8, 1.9))
    for i, ((name, n), c) in enumerate(zip(rows, colors)):
        ax.barh(i, 34, height=0.6, color=PANEL, linewidth=0)
        ax.barh(i, n, height=0.6, color=c, linewidth=0)
        ax.text(n + 0.6, i, f"{n}/34", va="center", fontsize=9, fontweight="bold")
    ax.axvline(26, color=INK_2, linewidth=0.8)
    ax.set_yticks(range(len(rows)), [r[0] for r in rows])
    ax.invert_yaxis()
    ax.set_xlim(0, 34)
    ax.set_xticks([0, 10, 20, 26, 34])
    ax.set_xlabel("Juliet cases detected (line: 26 = all detectable)")
    clean(ax)
    save(fig, "fig_juliet")


# ----------------------------------------------------------------- 7. area
def fig_area():
    blocks = [("AXI SmartConnect", 7442), ("MIG (DDR3)", 4576), ("MicroBlaze", 3127),
              ("timer + UART + MDM", 470), ("Tag Engine", 353)]
    fig, ax = plt.subplots(figsize=(4.8, 2.3))
    for i, (name, luts) in enumerate(blocks):
        eng = name == "Tag Engine"
        ax.barh(i, luts, height=0.62, color=COL[FULL] if eng else CONTEXT, linewidth=0)
        ax.text(luts + 80, i, f"{luts:,}", va="center", fontsize=9, fontweight="bold" if eng else "normal")
    ax.set_yticks(range(len(blocks)), [b[0] for b in blocks])
    ax.invert_yaxis()
    ax.set_xlim(0, 8600)
    ax.set_xlabel("LUTs (system: 16,008 of 32,600)")
    clean(ax)
    save(fig, "fig_area")


# ----------------------------------------------------------------- 8. Pareto
def fig_pareto():
    # Engine LUTs: SW = 0 and full = 353 are measured; HW = 353 - 125 (measured step when retag + LFSR
    # were added); the retag/LFSR split of the 125 (~100 / ~25) is estimated -> hollow markers.
    luts = {"SW": 0, "HW": 228, "HW+LFSR": 253, "HW+retag": 328, FULL: 353}
    measured = {"SW", FULL}
    trees = {"SW": TREES["SW checked"] / 1e6, **{dp: TREES[dp][0] / 1e6 for dp in DPS[1:]}}
    kb = {dp: ALLOC_NEW[dp][3] + FREE_1KB[dp] for dp in DPS}
    fig, axes = plt.subplots(1, 2, figsize=(7.2, 2.8))
    offsets = [{"SW": (7, -3), "HW": (-14, 8), "HW+LFSR": (-10, -15), "HW+retag": (-22, 8), FULL: (6, -12)},
               {"SW": (7, -3), "HW": (-10, 8), "HW+LFSR": (8, -3), "HW+retag": (-50, 6), FULL: (-10, 8)}]
    for ax, ys, ylabel, off in ((axes[0], trees, "trees run time (M cycles)", offsets[0]),
                                (axes[1], kb, "1 KB malloc + free (cycles)", offsets[1])):
        for dp in DPS:
            filled = dp in measured
            ax.scatter(luts[dp], ys[dp], s=55, marker=MARK[dp], zorder=3, linewidth=1.4,
                       color=COL[dp] if filled else "white", edgecolor=COL[dp])
            ax.annotate(dp, (luts[dp], ys[dp]), textcoords="offset points", xytext=off[dp], fontsize=8.5)
        ax.set_xlabel("Tag Engine LUTs")
        ax.set_ylabel(ylabel)
        ax.set_xlim(-20, 430)
        clean(ax, grid_axis="both")
    axes[0].set_ylim(100, 150)
    axes[1].set_ylim(0, 7000)
    axes[1].legend(handles=[Line2D([], [], marker="o", color=INK_2, linestyle="", label="measured"),
                            Line2D([], [], marker="o", color="white", markeredgecolor=INK_2, linestyle="",
                                   label="LUTs estimated")],
                   frameon=False, fontsize=8.5, loc="center right")
    fig.tight_layout()
    save(fig, "fig_pareto")


if __name__ == "__main__":
    fig_access_cost()
    fig_alloc_dse()
    fig_small_fixes()
    fig_workloads()
    fig_overhead_dp()
    fig_juliet()
    fig_area()
    fig_pareto()
