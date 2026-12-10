#!/usr/bin/env python3
"""Compare one Maule event window with and without real context. Requires Matplotlib."""

import argparse
import csv
from datetime import datetime
import io
import json
import math
from pathlib import Path
import subprocess

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

ROOT = Path(__file__).resolve().parents[2]
START = "2010-02-27T06:53:15Z"
END = "2010-02-27T06:54:15Z"


def read(start, end, context):
    fixture = ROOT / "tests/reference/zne"
    result = subprocess.run([
        "node", str(ROOT / "bin/stationresp.cjs"), "correct-zne", str(fixture / "anmo.xml"),
        "--input", str(fixture / "anmo.mseed"), "--channels", "IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ",
        "--from", start, "--until", end, "--context", str(context), "--band", "0.02,0.04,4,8",
    ], check=True, capture_output=True, text=True)
    return {row["time_utc"]: [float(row[name + "_m_s"]) * 1e6 for name in ("up", "north", "east")]
            for row in csv.DictReader(io.StringIO(result.stdout))}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    full = read("2010-02-27T06:52:00Z", "2010-02-27T06:55:00Z", 0)
    narrow = read(START, END, 0)
    padded = read(START, END, 30)
    if narrow.keys() != padded.keys() or not narrow.keys() <= full.keys():
        raise ValueError("output clocks differ")
    origin = datetime.fromisoformat(START.replace("Z", "+00:00"))
    seconds = [(datetime.fromisoformat(t.replace("Z", "+00:00")) - origin).total_seconds() for t in narrow]
    colors = ["#253e4b", "#c47432", "#087f86"]
    plt.rcParams.update({"font.size": 10, "font.family": "DejaVu Sans", "axes.spines.top": False,
                         "axes.spines.right": False, "axes.edgecolor": "#93a3aa"})
    fig = plt.figure(figsize=(11.6, 7.2), facecolor="white")
    grid = fig.add_gridspec(3, 2, left=0.09, right=0.965, top=0.77, bottom=0.17, hspace=0.4, wspace=0.23)
    fig.text(0.09, 0.93, "Event-window calibration", size=23, weight="bold", color=colors[0])
    fig.text(0.09, 0.88, "Maule earthquake at ANMO  ·  27 February 2010  ·  06:53:15–06:54:15 UTC", color="#49626f")
    fig.text(0.09, 0.815, "Ground velocity (µm/s)", weight="bold", color=colors[0])
    fig.text(0.57, 0.815, "Difference from 3-minute calibration (µm/s)", weight="bold", color=colors[0])
    metrics = {}
    handles = []
    for index, axis in enumerate(("Up", "North", "East")):
        reference, plain, context = [[series[t][index] for t in narrow] for series in (full, narrow, padded)]
        differences = [[v - r for v, r in zip(values, reference)] for values in (plain, context)]
        rms = [math.sqrt(math.fsum(v * v for v in values) / len(values)) for values in differences]
        metrics[axis.lower()] = {"no_context_rms_um_s": rms[0], "context_30s_rms_um_s": rms[1]}
        ax = fig.add_subplot(grid[index, 0])
        for values, color, label in zip((reference, plain, context), colors,
                                        ("3-minute calibration, then cropped", "60-second window only", "30 seconds of real context per side")):
            line, = ax.plot(seconds, values, lw=1.0, color=color, label=label)
            if index == 0:
                handles.append(line)
        ax.text(0.015, 0.91, axis, transform=ax.transAxes, weight="bold", va="top", color=colors[0])
        delta = fig.add_subplot(grid[index, 1])
        delta.axhline(0, color=colors[0], lw=0.65)
        for values, color in zip(differences, colors[1:]):
            delta.plot(seconds, values, lw=1.0, color=color)
        delta.text(0.02, 0.91, f"RMS: {rms[0]:.3f} → {rms[1]:.3f} µm/s", transform=delta.transAxes,
                   fontsize=9, va="top", bbox={"facecolor": "white", "edgecolor": "none", "alpha": 0.9})
        for panel in (ax, delta):
            panel.set_xlim(0, 60)
            panel.set_xticks(range(0, 61, 15))
            panel.grid(axis="x", color="#dce5e8", lw=0.6)
            panel.tick_params(labelbottom=index == 2)
            if index == 2:
                panel.set_xlabel("Seconds after 06:53:15 UTC")
    fig.legend(handles=handles, loc="lower center", bbox_to_anchor=(0.53, 0.075), ncol=3, frameon=False, fontsize=9)
    fig.text(0.09, 0.035, "Same 1,200 output samples. Band: 0.02 / 0.04 / 4 / 8 Hz. Context needs depend on the waveform and passband.",
             fontsize=9, color="#49626f")
    fig.savefig(args.output, dpi=150)
    plt.close(fig)
    print(json.dumps(metrics, indent=2))


if __name__ == "__main__":
    main()
