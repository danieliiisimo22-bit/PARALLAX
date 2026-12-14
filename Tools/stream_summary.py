"""Summarize PLX_PROBE sample logs without printing credentials or image data."""
from pathlib import Path
import re
from statistics import median
import sys

def describe(values):
    if not values:
        return "n/a"
    ordered = sorted(values)
    return f"n={len(values)} p50={median(values):.2f} p95={ordered[(95*len(values)+99)//100-1]:.2f} max={max(values):.2f}"

for file in sys.argv[1:]:
    text = Path(file).read_text(errors="replace").splitlines()
    rows = [line.split() for line in text if line.startswith("PLX RX ")]
    if not rows:
        print("No samples")
        continue
    count, seq = int(rows[-1][2]), int(rows[-1][4])
    print(Path(file).name, "received/seq",count,seq,"missing %.2f%%" % (100*(seq-count)/seq))
    for label,key in [("Valid Z","valid"),("Skew ms","ms"),("RTT ms","RTT"),("Estimated one-way ms","≈")]:
        vals = [float(row[row.index(key)+1]) for row in rows if key in row]
        print(label,describe(vals))
    print("Rate Mb/s", describe([float(row[row.index("Mb/s")-1]) for row in rows if "Mb/s" in row]))
    print("Predicted Z bytes",describe([int(row[row.index("packed")+2]) for row in rows if "packed" in row and row[row.index("packed")+1]=="true"]))
    print("Graph FPS",describe([float(line.split(" fps GPU")[0].split()[-1]) for line in text if " true " in line and line.startswith("PLX presented")]))
    print("Previews", len([line for line in text if "PLX node preview" in line]))
