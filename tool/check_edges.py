"""Check lossless edge_probe captures with OpenCV and NumPy."""
import argparse
import cv2
import numpy as np


def inspect(image, single=False):
    if image is None:
        raise ValueError("unreadable image")
    mask = cv2.inRange(image, (38, 13, 0), (62, 37, 21))
    boxes = cv2.connectedComponentsWithStats(mask)[2][1:]
    panels = sorted(tuple(map(int, (y, x, w, h))) for x, y, w, h, area in boxes
                    if min(w, h) >= 100 and area > w*h*(0.6 if single else 0.8))
    if len(panels) != (1 if single else 2):
        raise ValueError(f"unexpected test panels {panels}")
    if not single:
        (y, x, w, h), (v, u, a, b) = panels
        if not (v >= y+h and abs(x-u) < 5 and abs(w-a) < 5
                and 0.97 < w/h < 1.15 and 1.78 < a/b < 1.98):
            raise ValueError(f"wrong geometry {panels}")
    bright = image.min(axis=2) > 110
    defects = []
    for y, x, w, h in panels:
        for name, pixels, start, end, lo, hi in (
            ("vertical", bright, x, x+w, y, y+h),
            ("horizontal", bright.T, y, y+h, x, x+w),
        ):
            if single and name == "horizontal":  # archived macOS window title
                continue
            for edge in (start, end):
                for i in range(max(0, edge-3), min(edge+3, pixels.shape[1])):
                    if pixels[lo:hi, i].mean() >= 0.75:
                        defects.append((name, int(i)))
    return panels, defects


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--single", action="store_true", help="legacy vertical-only capture")
    parser.add_argument("images", nargs="+")
    args = parser.parse_args()
    failed = False
    for path in args.images:
        try:
            boxes, lines = inspect(cv2.imread(path), args.single)
            print(path, boxes, "bright seams", lines)
            failed |= bool(lines)
        except ValueError as error:
            print(path, error)
            failed = True
    raise SystemExit(int(failed))
