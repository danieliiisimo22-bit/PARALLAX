"""Create a synthetic, metre-scale RGB surface to test the viewer without a camera."""

import math
from pathlib import Path
import struct
import sys


def generate(path):
    width, height = 480, 270
    with path.open("xb") as stream:
        stream.write(
            ("ply\nformat binary_little_endian 1.0\ncomment synthetic wave surface\n"
             f"element vertex {width * height}\n"
             "property float x\nproperty float y\nproperty float z\n"
             "property uchar red\nproperty uchar green\nproperty uchar blue\n"
             "end_header\n").encode("ascii")
        )
        for row in range(height):
            y = 2.0 * row / (height - 1)
            for col in range(width):
                x = 3.4 * (col / (width - 1) - 0.5)
                height_field = math.sin(5*x + 3*y) * math.cos(6*y - x)
                z = 1.1 + 0.24 * height_field
                rgb = (int(120 + 98*height_field), int(55 + 90*y), int(155 - 52*x))
                stream.write(struct.pack("<fffBBB", x, y, z, *rgb))


if __name__ == "__main__":
    generate(Path(sys.argv[1]))
