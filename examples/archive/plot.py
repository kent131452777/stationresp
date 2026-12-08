#!/usr/bin/env python3
"""Plot the delivered CLI's independently calibrated dropout segments."""

import csv
from datetime import datetime, timedelta
import io
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

import matplotlib
matplotlib.use("Agg")
import matplotlib.dates as mdates
import matplotlib.pyplot as plt

ROOT = Path(__file__).resolve().parents[2]


def main():
    output = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("archive-gaps.png")
    with TemporaryDirectory(prefix="stationresp-plot-") as temporary:
        folder = Path(temporary)
        subprocess.run([sys.executable, str(ROOT / "tests/archive_reference.py"),
                        "--write-example", str(folder)], check=True)
        result = subprocess.run(["node", str(ROOT / "bin/stationresp.cjs"), "correct-archive",
                                 str(folder / "stations.xml"), "--input", str(folder / "recordings.mseed"),
                                 "--band", "0.02,0.04,4,8"], check=True, capture_output=True, text=True)
    segments = {}
    for row in csv.DictReader(io.StringIO(result.stdout)):
        key = (row["source_id"], int(row["segment"]))
        times, values = segments.setdefault(key, ([], []))
        times.append(datetime.fromisoformat(row["time_utc"].replace("Z", "+00:00")))
        values.append(float(row["velocity_m_s"]) * 1e6)
    figure, axes = plt.subplots(2, 1, figsize=(11, 6.2), sharex=True, layout="constrained")
    for ax, station, color in zip(axes, ("ANMO", "COLA"), ("#216b89", "#955a29")):
        runs = [run for (sid, _), run in segments.items() if f"_{station}_" in sid]
        for times, values in runs:
            ax.plot(times, values, color=color, linewidth=0.85)
        start = runs[0][0][-1] + timedelta(seconds=0.05)
        end = runs[1][0][0]
        ax.axvspan(start, end, color="#e0e1e2", alpha=0.9, zorder=0)
        ax.text(start + (end - start) / 2, 0.96, f"{(end-start).total_seconds():.2f} s gap",
                transform=ax.get_xaxis_transform(), ha="center", va="top", fontsize=10)
        ax.set_title(f"IU.{station}.00.BHZ", loc="left", fontsize=11, fontweight="bold")
        ax.set_ylabel("Vertical velocity (µm/s)")
        ax.grid(alpha=0.18)
        ax.spines[["top", "right"]].set_visible(False)
    axes[-1].xaxis.set_major_formatter(mdates.DateFormatter("%H:%M"))
    axes[-1].set_xlabel("UTC · 27 February 2010")
    figure.suptitle("Independent calibration across missing records", fontsize=17)
    figure.supxlabel("EarthScope recordings · one original record removed per station · 11,180 retained samples",
                       fontsize=9, color="#555555")
    figure.savefig(output, dpi=170, facecolor="white")
    print(output)


if __name__ == "__main__":
    main()
