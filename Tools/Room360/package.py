"""Package a centred Y-up, metre-scale RGB point cloud into a standalone local viewer."""
import argparse
import base64
from pathlib import Path

import numpy as np


def package(source, target, views):
    with source.open("rb") as stream:
        head = []
        for _ in range(100):
            line = stream.readline(512).decode("ascii").strip()
            if line == "end_header":
                break
            if not line.startswith("comment "):
                head.append(line)
        else:
            raise ValueError("Missing PLY header")
        if (head[:2] != ["ply", "format binary_little_endian 1.0"]
                or len(head) != 9 or not head[2].startswith("element vertex ")
                or head[3:] != ["property float " + k for k in "xyz"] +
                ["property uchar " + k for k in ("red", "green", "blue")]):
            raise ValueError("Expected little-endian XYZ Float32 and RGB UInt8")
        n = int(head[2].split()[-1])
        if n <= 0 or source.stat().st_size - stream.tell() != n * 15:
            raise ValueError("Unexpected PLY length")
        data = np.fromfile(stream, dtype=[("pos", "<f4", 3), ("rgb", "u1", 3)])
    xyz = data["pos"]
    if not np.isfinite(xyz).all() or np.max(np.abs(xyz)) > 32:
        raise ValueError("Coordinates outside the supported range")
    buf = np.zeros((n, 10), dtype="u1")
    buf[:, :6] = np.round(xyz * 1000).astype("<i2").view("u1")
    buf[:, 6:9] = data["rgb"]
    html = Path(__file__).with_name("viewer.html").read_text()
    html = html.replace("_BOUNDS_", str([xyz.min(axis=0).tolist(), xyz.max(axis=0).tolist()]))
    html = html.replace("_VIEWS_", f"{views} VISTAS" if views else "RGB-D")
    html = html.replace("_COUNT_", f"{n:,} PUNTOS".replace(",", "."))
    target.write_text(html.replace("_DATA_", base64.b64encode(buf).decode("ascii")))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("target", type=Path)
    parser.add_argument("--views", type=int)
    args = parser.parse_args()
    if args.target.exists():
        parser.error("Choose a new output file")
    package(args.source, args.target, args.views)
