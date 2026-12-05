#!/usr/bin/env python3
"""Plot the Maule event example from the distributed CLI. Requires Matplotlib."""

import argparse
import csv
from datetime import datetime
import io
import math
from pathlib import Path
import subprocess

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.ticker import MaxNLocator

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="output image file, for example maule.png")
    args = parser.parse_args()
    archive = ROOT / "tests/reference/zne"
    result = subprocess.run([
        "node", str(ROOT / "bin/stationresp.cjs"), "correct-zne", str(archive / "anmo.xml"),
        "--input", str(archive / "anmo.mseed"),
        "--channels", "IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ",
        "--from", "2010-02-27T06:52:00Z", "--until", "2010-02-27T06:55:00Z",
        "--band", "0.02,0.04,4,8",
    ], check=True, capture_output=True, text=True)
    rows = list(csv.DictReader(io.StringIO(result.stdout)))
    clock = [datetime.fromisoformat(row["time_utc"].replace("Z", "+00:00")) for row in rows]
    origin = clock[0].replace(second=0, microsecond=0)
    seconds = [(t - origin).total_seconds() for t in clock]
    up, north, east = [
        [float(row[name + "_m_s"]) * 1e6 for row in rows] for name in ("up", "north", "east")
    ]
    peak = max(range(len(rows)), key=lambda i: math.hypot(north[i], east[i]))
    bearing = math.degrees(math.atan2(east[peak], north[peak])) % 360
    peak_utc = clock[peak].strftime("%H:%M:%S.%f")
    labels = [("Up", up, "#783f60"), ("North", north, "#00776c"), ("East", east, "#315c9b")]
    common_limit = 5 * math.ceil(max(abs(v) for _, values, _ in labels for v in values) / 5)
    horizontal_limit = 5 * math.ceil(max(abs(v) for values in (east, north) for v in values) / 5)

    plt.rcParams.update({"font.size": 10, "font.family": "DejaVu Sans",
                         "axes.spines.top": False, "axes.spines.right": False,
                         "axes.edgecolor": "#839094", "xtick.color": "#35464e",
                         "ytick.color": "#35464e", "svg.fonttype": "none"})
    fig = plt.figure(figsize=(11.1, 5.8), facecolor="white")
    grid = fig.add_gridspec(3, 2, width_ratios=(1.95, 1), left=0.09, right=0.965,
                            top=0.80, bottom=0.17, hspace=0.38, wspace=0.27)
    fig.text(0.075, 0.92, "Three-component ground velocity", size=22, weight="bold", color="#162d38")
    fig.text(0.075, 0.858, "2010 Maule earthquake  ·  Albuquerque, New Mexico (IU.ANMO.00)  ·  27 February 2010",
             size=11, color="#435861")
    for index, (label, values, color) in enumerate(labels):
        ax = fig.add_subplot(grid[index, 0])
        ax.axhline(0, lw=0.6, color="#a4aeb1")
        ax.axvline(seconds[peak], lw=0.85, color="#77878b", ls=(0, (3, 3)))
        ax.plot(seconds, values, color=color, lw=0.85)
        ax.scatter(seconds[peak], values[peak], color=color, s=12, zorder=3)
        ax.text(0, 1.02, label, transform=ax.transAxes, color=color, weight="bold")
        ax.set(xlim=(0, 180), ylim=(-1.05 * common_limit, 1.05 * common_limit),
               xticks=range(0, 181, 30), yticks=(-common_limit, 0, common_limit))
        ax.grid(axis="x", color="#dce2e3", lw=0.5)
        ax.tick_params(length=3, labelbottom=index == 2)
        if index == 2:
            ax.set_xlabel("Seconds after 06:52:00 UTC")
    fig.text(0.016, 0.46, "Ground velocity (µm/s)", rotation=90, va="center", color="#35464e")

    ax = fig.add_subplot(grid[:, 1], aspect="equal")
    ax.axvline(0, color="#9aa6a9", lw=0.7)
    ax.axhline(0, color="#9aa6a9", lw=0.7)
    ax.plot(east, north, color="#748e9b", alpha=0.55, lw=0.65)
    ax.annotate("", xy=(east[peak], north[peak]), xytext=(0, 0),
                arrowprops={"arrowstyle": "-|>", "color": "#a14730", "lw": 2.0,
                            "mutation_scale": 14, "shrinkA": 0, "shrinkB": 0})
    ax.set(xlim=(-horizontal_limit, horizontal_limit), ylim=(-horizontal_limit, horizontal_limit),
           xlabel="East velocity (µm/s)", ylabel="North velocity (µm/s)")
    ax.xaxis.set_major_locator(MaxNLocator(5, symmetric=True))
    ax.yaxis.set_major_locator(MaxNLocator(5, symmetric=True))
    ax.set_title("Horizontal motion", loc="left", weight="bold", pad=8)
    ax.text(0.0, -0.29, f"Peak speed {math.hypot(north[peak], east[peak]):.2f} µm/s   ·   {bearing:.2f}°",
            transform=ax.transAxes, color="#883d2c", weight="bold", fontsize=9)
    fig.text(0.075, 0.041, f"The dashed line marks peak horizontal speed at {peak_utc} UTC.  "
             "Waveforms and sensor orientations from EarthScope / Global Seismographic Network.",
             fontsize=8.3, color="#52656c")
    fig.savefig(args.output, dpi=150)
    plt.close(fig)


if __name__ == "__main__":
    main()
