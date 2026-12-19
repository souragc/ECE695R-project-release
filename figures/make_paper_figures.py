"""Vector PDF charts for the LaTeX report (Overleaf folder figures/), from the same data as make_figures.py.

Run:  python make_paper_figures.py <this folder> <overleaf figures folder>
Adds fig_pareto_col: the two Pareto panels stacked for column width."""
import os, sys
sys.path.insert(0, sys.argv[1])
import matplotlib.pyplot as plt
import make_figures as m
OUT = sys.argv[2]
plt.rcParams["pdf.fonttype"] = 42
def save(fig, name):
    fig.savefig(os.path.join(OUT, name + ".pdf"), bbox_inches="tight", pad_inches=0.02)
    plt.close(fig); print("wrote", name)
m.save = save
for f in (m.fig_access_cost, m.fig_alloc_dse, m.fig_small_fixes, m.fig_workloads, m.fig_pareto, m.fig_juliet):
    f()

# Column-width Pareto: the two panels of make_figures.fig_pareto stacked vertically.
from matplotlib.lines import Line2D
def pareto_col():
    luts = {"SW": 0, "HW": 228, "HW+LFSR": 253, "HW+retag": 328, m.FULL: 353}
    measured = {"SW", m.FULL}
    trees = {"SW": m.TREES["SW checked"] / 1e6, **{dp: m.TREES[dp][0] / 1e6 for dp in m.DPS[1:]}}
    kb = {dp: m.ALLOC_NEW[dp][3] + m.FREE_1KB[dp] for dp in m.DPS}
    # Drawn at 3.5 in = \columnwidth (include at full width, so font sizes are final sizes).
    fig, axes = plt.subplots(2, 1, figsize=(3.5, 2.1))
    offsets = [{"SW": (6, -3), "HW": (-19, -1), "HW+LFSR": (-44, -8), "HW+retag": (-14, 5), m.FULL: (6, -4)},
               {"SW": (6, -3), "HW": (-19, -3), "HW+LFSR": (7, -3), "HW+retag": (-46, 0), m.FULL: (6, 1)}]
    for ax, ys, ylabel, off in ((axes[0], trees, "(a) trees\n(M cycles)", offsets[0]),
                                (axes[1], kb, "(b) 1 KB alloc\n+ free (cycles)", offsets[1])):
        for dp in m.DPS:
            filled = dp in measured
            ax.scatter(luts[dp], ys[dp], s=26, marker=m.MARK[dp], zorder=3, linewidth=1.1,
                       color=m.COL[dp] if filled else "white", edgecolor=m.COL[dp])
            ax.annotate(dp, (luts[dp], ys[dp]), textcoords="offset points", xytext=off[dp], fontsize=7)
        ax.set_ylabel(ylabel, fontsize=7)
        ax.set_xlim(-20, 470)
        ax.tick_params(labelsize=6.5, pad=1.5)
        m.clean(ax, grid_axis="both")
    axes[0].tick_params(labelbottom=False)
    axes[1].set_xlabel("Tag Engine LUTs", fontsize=7, labelpad=1)
    axes[0].set_ylim(100, 152)
    axes[1].set_ylim(0, 7400)
    axes[0].legend(handles=[Line2D([], [], marker="o", markersize=4.5, color=m.INK_2, linestyle="",
                                   label="measured LUTs"),
                            Line2D([], [], marker="o", markersize=4.5, color="white", markeredgecolor=m.INK_2,
                                   linestyle="", label="estimated LUTs")],
                   frameon=False, fontsize=6.5, loc="upper right", handletextpad=0.2, borderpad=0.1)
    fig.tight_layout(h_pad=0.3, pad=0.2)
    save(fig, "fig_pareto_col")
pareto_col()


# Column-width redraws of diag_pointer.svg and diag_heap_tags.svg (the slide versions are 860 px wide and
# their text is ~3 pt at column width). Drawn at 3.5 in = \columnwidth, so font sizes here are final sizes.
from matplotlib.patches import Rectangle
LIVE_FILL, HDR_FILL = "#e3dbcf", "#e6e6e6"

def _canvas(h_in, ymax):
    fig = plt.figure(figsize=(3.5, h_in))
    ax = fig.add_axes([0, 0, 1, 1])
    ax.set_xlim(0, 100); ax.set_ylim(0, ymax); ax.axis("off")
    return fig, ax

def pointer_col():
    fig, ax = _canvas(0.9, 30)
    fields = [("1", "31", "1", 7, False), ("tag", "30..27", "1110 (14)", 18, True),
              ("heap", "26..22", "10000", 15, False), ("granule index", "21..4", "00 0000 0000 0000 0001", 43, False),
              ("byte", "3..0", "0000", 11, False)]
    x = 3
    for name, bits, val, w, hi in fields:
        ax.add_patch(Rectangle((x, 13), w, 8, facecolor=LIVE_FILL if hi else "white",
                               edgecolor=m.GOLD if hi else m.INK_2, linewidth=1.2 if hi else 0.7))
        cx = x + w / 2
        ax.text(cx, 23, bits, ha="center", va="bottom", fontsize=6.5, color=m.INK_2)
        ax.text(cx, 17, name, ha="center", va="center", fontsize=7.5,
                color=m.GOLD if hi else m.INK, fontweight="bold" if hi else "normal")
        ax.text(cx, 9.5, val, ha="center", va="center", fontsize=6.5, color=m.INK_2, family="monospace")
        x += w
    ax.text(3, 2.5, "p = 0xF400_0010  →  DDR sees 0x8400_0010 (tag bits cleared)", fontsize=7,
            va="center", color=m.INK)
    save(fig, "diag_pointer_col")

def heap_col():
    fig, ax = _canvas(1.3, 37)
    g, x0, y0, h = 12.5, 4, 15, 9
    def box(i, tag, kind, frac=1.0, off=0.0):
        x = x0 + (i + off) * g
        if kind == "hdr":
            fc, ec, ls = HDR_FILL, m.INK_2, "-"
        elif kind == "live":
            fc, ec, ls = LIVE_FILL, m.GOLD, "-"
        elif kind == "slack":
            fc, ec, ls = m.PANEL, m.GOLD, "--"
        else:
            fc, ec, ls = "white", m.INK_2, "-"
        ax.add_patch(Rectangle((x, y0), g * frac, h, facecolor=fc, edgecolor=ec, linestyle=ls, linewidth=0.8))
        if tag is not None:
            ax.text(x + g * frac / 2, y0 + h / 2, str(tag), ha="center", va="center", fontsize=8, fontweight="bold")
    box(0, 15, "hdr"); box(1, 7, "live"); box(2, 7, "live")
    box(3, 7, "live", 0.5); box(3, None, "slack", 0.5, 0.5)
    box(4, 15, "hdr"); box(5, 0, "free"); box(6, 0, "free")
    top, slack_x = y0 + h + 0.6, x0 + 3.75 * g
    ax.text(x0 + 2.5 * g, y0 - 2.5, "p (tag 7)", ha="center", va="center", fontsize=7, color=m.INK_2)
    ax.text(x0 + 6 * g, y0 - 2.5, "q, freed", ha="center", va="center", fontsize=7, color=m.INK_2)
    # overflow past p's last granule lands on q's header
    ax.annotate("", xy=(x0 + 4.4 * g, top), xytext=(slack_x, top),
                arrowprops=dict(arrowstyle="-|>", color=m.GOLD, lw=1.0, connectionstyle="arc3,rad=-0.6"))
    ax.text(x0 + 3.2 * g, 33, "overflow: caught", ha="center", va="center", fontsize=7, color=m.GOLD)
    # use after free lands on tag 0
    ax.annotate("", xy=(x0 + 5.5 * g, top), xytext=(x0 + 5.5 * g, 31),
                arrowprops=dict(arrowstyle="-|>", color=m.GOLD, lw=1.0))
    ax.text(x0 + 5.5 * g, 33, "use after free: caught", ha="center", va="center", fontsize=7, color=m.GOLD)
    # access in the slack of the last granule
    ax.annotate("", xy=(slack_x, y0 - 0.6), xytext=(slack_x, 8.5),
                arrowprops=dict(arrowstyle="-|>", color=m.INK, lw=1.0))
    ax.text(slack_x, 6, "slack: not caught", ha="center", va="center", fontsize=7, color=m.INK)
    ax.text(x0, 1.5, "0 = free  ·  15 = header  ·  1–14 = live", fontsize=6.5,
            va="center", color=m.INK_2)
    save(fig, "diag_heap_col")

pointer_col()
heap_col()
