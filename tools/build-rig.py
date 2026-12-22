# /// script
# requires-python = ">=3.10"
# dependencies = ["numpy", "opencv-python-headless", "scipy"]
# ///
"""Measure every seated illustration and write rig.json.

    uv run tools/build-rig.py [--debug DIR]

The app animates one flat painting per cat. This script finds what the shader
needs to take it apart: the irises, the ears, the nose, the chin and the seam
where the body overlaps the tail. SEAMS and EYES are rough hand marks; the
script snaps them to the paint. Rerun it after changing or adding a coat.
All output is in pixels of the 768-pixel-tall source illustration.
"""
import json
import sys
from pathlib import Path

import cv2
import numpy as np
from scipy.ndimage import gaussian_filter1d

ROOT = Path(__file__).resolve().parent.parent

# Rough (y, x) marks down the right edge of the body, in front of the tail.
SEAMS = {
    "ragdoll": [(320, 520), (360, 522), (400, 523), (430, 517), (440, 525), (480, 546), (520, 555), (560, 560), (600, 562), (640, 557), (680, 542), (700, 528), (712, 520)],
    "midnight": [(320, 514), (360, 522), (400, 529), (440, 544), (480, 565), (520, 576), (540, 580), (560, 585), (600, 589), (640, 587), (680, 579), (700, 572), (715, 563)],
    "golden": [(320, 532), (360, 548), (400, 554), (440, 562), (480, 574), (520, 582), (560, 588), (600, 587), (640, 578), (680, 563), (720, 541), (738, 519)],
    "silver": [(300, 538), (320, 542), (360, 545), (400, 547), (440, 553), (480, 562), (520, 567), (560, 571), (600, 577), (640, 571), (680, 558), (720, 532), (735, 517)],
    "orange": [(320, 540), (360, 540), (400, 540), (440, 542), (480, 549), (520, 559), (560, 571), (600, 577), (640, 574), (680, 564), (720, 542), (740, 523)],
    "seal": [(310, 529), (320, 533), (360, 535), (400, 538), (440, 543), (480, 553), (520, 565), (560, 570), (600, 575), (640, 571), (680, 559), (720, 531), (730, 522)],
    "lihua": [(352, 533), (372, 540), (400, 549), (440, 556), (480, 561), (520, 565), (560, 569), (600, 570), (640, 565), (680, 556), (720, 535), (742, 513)],
    "exotic": [(240, 578), (300, 570), (325, 554), (360, 556), (400, 558), (440, 565), (480, 573), (520, 582), (560, 587), (600, 588), (640, 582), (680, 569), (720, 545), (738, 523)],
    "devonRex": [(415, 516), (440, 527), (480, 547), (520, 564), (560, 577), (600, 588), (640, 591), (680, 586), (700, 577), (720, 558), (728, 547)],
    "maineCoon": [(335, 538), (360, 543), (400, 548), (440, 550), (480, 550), (520, 550), (560, 555), (600, 563), (640, 555), (680, 550), (720, 533), (745, 514)],
    "siamese": [(365, 476), (385, 487), (400, 494), (440, 509), (480, 524), (520, 539), (560, 550), (600, 554), (640, 548), (680, 533), (720, 502), (742, 480)],
    "americanShorthair": [(365, 513), (400, 526), (440, 547), (480, 560), (520, 568), (560, 573), (600, 574), (640, 567), (680, 552), (720, 526), (742, 500)],
    "sphynx": [(380, 498), (415, 506), (440, 524), (480, 549), (520, 566), (560, 574), (590, 580), (620, 586), (650, 589), (670, 589), (690, 584)],
}
# Dark or low-contrast coats keep the drawn curve instead of snapping to fur.
SNAP = {"midnight": 0, "devonRex": 3, "sphynx": 4}
# Eye marks in the app's 179 x 186 seated frame, whose origin is (48, 6).
EYES = {
    "ragdoll": [(113, 55), (143.3, 54.3)], "midnight": [(114, 55.5), (146, 55.5)],
    "devonRex": [(121, 51), (153, 51)], "maineCoon": [(114, 61), (140, 61)],
    "siamese": [(113, 58), (144, 57)], "americanShorthair": [(108, 59), (142, 59)],
    "sphynx": [(117, 60), (149, 60)], "golden": [(110.5, 55), (141.5, 55)],
    "silver": [(111, 54), (142.5, 54)], "orange": [(112, 58), (143.5, 58)],
    "seal": [(111.5, 55), (142.5, 54)], "lihua": [(113.5, 58), (145.5, 58)],
    "exotic": [(114, 55), (149.5, 54)],
}
# How far loose fur drifts, and how much the coat gives under the pointer.
FLUFF = {"ragdoll": 1, "midnight": 0.35, "golden": 0.8, "silver": 0.9, "orange": 0.8, "seal": 1, "lihua": 0.45,
         "exotic": 0.7, "devonRex": 0.3, "maineCoon": 1.2, "siamese": 0.4, "americanShorthair": 0.45, "sphynx": 0}
# The seam touches the tail below this row. Above it there is daylight.
CONTACT = {"midnight": 528, "sphynx": 592, "exotic": 325}
NOSE = {"exotic": 0.15}  # Flat face, high nose.
STEP = 6


def source(name, variant=""):
    file = {"ragdoll": "ragdoll", "midnight": "bombay"}.get(name)
    return ROOT / f"{file}{variant}.png" if file else ROOT / "Coats" / f"{name}{variant}.png"


def find_eye(image, mark):
    """Flood the flat iris from its mark, then fit an ellipse to the outline."""
    x, y = map(int, mark)
    lab = cv2.cvtColor(image[:, :, :3], cv2.COLOR_BGR2LAB).astype(float)
    seed = np.median(lab[y - 6:y + 7, x - 6:x + 7].reshape(-1, 3), axis=0)
    distance = np.linalg.norm((lab - seed) * [0.55, 1, 1], axis=2)
    window = np.zeros(distance.shape, np.uint8)
    cv2.circle(window, (x, y), 40, 1, -1)
    mask = ((distance < 27) & (window > 0)).astype(np.uint8)
    mask = cv2.morphologyEx(mask, cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (9, 9)))
    _, labels = cv2.connectedComponents(mask)
    mask = (labels == labels[y, x]).astype(np.uint8)
    contour = max(cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)[0], key=len)
    (cx, cy), (a, b), angle = cv2.fitEllipse(cv2.convexHull(contour))
    a, b = a / 2, b / 2
    if a < b:
        a, b, angle = b, a, angle + 90
    angle = (angle + 90) % 180 - 90
    return [round(cx, 2), round(cy, 2), round(a, 2), round(b, 2), round(float(np.radians(angle)), 4)]


def find_seam(name, image):
    marks = SEAMS[name]
    ys = np.arange(240, 768)
    rough = np.interp(ys, [m[0] for m in marks], [m[1] for m in marks])
    reach = SNAP.get(name, 11)
    if reach:
        lab = cv2.cvtColor(image[:, :, :3], cv2.COLOR_BGR2LAB).astype(float)
        lab = cv2.GaussianBlur(lab, (1, 9), 0)
        offsets = np.arange(-reach, reach + 1)
        cost = np.zeros((len(ys), len(offsets)))
        for r, y in enumerate(ys):
            for c, offset in enumerate(offsets):
                x = int(rough[r]) + offset
                if image[y, x - 8:x + 8, 3].min() > 200:
                    left, right = lab[y, x - 7:x - 1].mean(0), lab[y, x + 1:x + 7].mean(0)
                    cost[r, c] = -np.linalg.norm(left - right) - 0.8 * max(0, left[0] - right[0])
                cost[r, c] += 0.10 * offset * offset
        total, back = cost.copy(), np.zeros(cost.shape, int)
        for r in range(1, len(ys)):
            for c in range(len(offsets)):
                low, high = max(0, c - 1), min(len(offsets), c + 2)
                options = total[r - 1, low:high] + 3 * np.abs(np.arange(low, high) - c)
                back[r, c] = low + options.argmin()
                total[r, c] += options.min()
        c, path = int(total[-1].argmin()), []
        for r in range(len(ys) - 1, -1, -1):
            path.append(rough[r] + offsets[c])
            c = back[r, c]
        rough = np.array(path[::-1])
    # Above the contact row, and in the notch just below it, follow the daylight.
    for r, y in enumerate(ys):
        touch = CONTACT.get(name, marks[0][0])
        if y < touch + 30:
            reach = 26 if y < touch else 12
            xs = np.arange(int(rough[r]) - reach, int(rough[r]) + reach + 1)
            clear = image[y, xs, 3] < 20
            if clear.any():
                runs = np.split(xs[clear], np.flatnonzero(np.diff(xs[clear]) > 1) + 1)
                rough[r] = min(runs, key=lambda run: abs(np.clip(rough[r], run[0], run[-1]) - rough[r]) - 0.4 * min(len(run), 12)).mean()
    return gaussian_filter1d(rough, 3 if reach else 12, mode="nearest"), ys


def measure(name):
    image = cv2.imread(str(source(name)), cv2.IMREAD_UNCHANGED)
    height, width = image.shape[:2]
    solid = image[:, :, 3] > 128
    eyes = [find_eye(image, ((x - 48) * width / 179, (y - 6) * height / 186)) for x, y in EYES[name]]
    middle = (eyes[0][0] + eyes[1][0]) / 2
    eye_y = (eyes[0][1] + eyes[1][1]) / 2
    apart = eyes[1][0] - eyes[0][0]

    seam, rows = find_seam(name, image)
    right = np.zeros_like(solid)
    for x, y in zip(seam, rows):
        right[y, int(x):] = solid[y, int(x):]
    right[:240] = False
    _, labels, stats, _ = cv2.connectedComponentsWithStats(right.astype(np.uint8))
    tail = labels == 1 + stats[1:, 4].argmax()
    tail_rows = np.flatnonzero(tail.any(1))
    tail_top, tail_bottom = int(tail_rows[0]), int(tail_rows[-1])
    # The spine runs from the hidden root to the tip, one joint per slice.
    spine = []
    for t in np.linspace(0, 1, 9):
        y = tail_bottom - 14 + (tail_top + 14 - tail_bottom + 14) * t
        xs = np.flatnonzero(tail[int(y)])
        runs = np.split(xs, np.flatnonzero(np.diff(xs) > 3) + 1)
        run = max(runs, key=len) if name != "sphynx" else runs[-1]
        spine.append([float(run.mean()), float(y)])
    spine = np.array(spine)
    spine[:, 0] = gaussian_filter1d(spine[:, 0], 0.8, mode="nearest")

    # The crown is the lowest point of the skyline between the ears.
    skyline = np.where(solid.any(0), solid.argmax(0), height)
    ears = []
    span = int(apart * 1.7)
    centre = skyline[int(middle - apart * 0.3):int(middle + apart * 0.3)]
    crown = float(np.median(centre))
    for side in (-1, 1):
        columns = np.arange(max(0, int(middle - span)), int(middle)) if side < 0 else np.arange(int(middle), min(width, int(middle + span)))
        tip_x = columns[skyline[columns].argmin()]
        tip = np.array([float(tip_x), float(skyline[tip_x])])
        # Aim the ear's hinge between the brow and the crown.
        root = np.array([middle + side * apart * 0.88, crown + (eye_y - crown) * 0.42])
        ears.append([round(v, 1) for v in (*root, *tip)])
    return {
        "size": [width, height],
        "eyes": eyes,
        "ears": ears,
        "crown": round(crown, 1),
        "nose": [round(middle, 1), round(eye_y + apart * NOSE.get(name, 0.5), 1)],
        "chin": round(eye_y + apart * 0.95, 1),
        "fluff": FLUFF[name],
        "seam": {"top": 240, "step": STEP, "contact": CONTACT.get(name, SEAMS[name][0][0]), "x": [round(float(v), 1) for v in seam[::STEP]]},
        "tail": [[round(float(x), 1), round(float(y), 1)] for x, y in spine],
    }


def draw(name, rig, folder):
    image = cv2.imread(str(source(name)), cv2.IMREAD_UNCHANGED).astype(float)
    alpha = image[:, :, 3:] / 255
    view = (image[:, :, :3] * alpha + np.array([150, 170, 120]) * (1 - alpha)).astype(np.uint8)
    for x, y, a, b, r in rig["eyes"]:
        cv2.ellipse(view, ((x, y), (2 * a, 2 * b), np.degrees(r)), (0, 0, 255), 1)
    for a, b, c, d in rig["ears"]:
        cv2.arrowedLine(view, (int(a), int(b)), (int(c), int(d)), (255, 0, 255), 2)
    seam = [[int(x), rig["seam"]["top"] + i * STEP] for i, x in enumerate(rig["seam"]["x"])]
    cv2.polylines(view, [np.array(seam)], False, (255, 255, 0), 1)
    cv2.polylines(view, [np.array(rig["tail"], int)], False, (0, 255, 0), 2)
    cv2.circle(view, tuple(int(v) for v in rig["nose"]), 4, (0, 255, 0), -1)
    cv2.line(view, (150, int(rig["chin"])), (500, int(rig["chin"])), (0, 200, 255), 1)
    view = cv2.copyMakeBorder(view, 0, 0, 0, 740 - view.shape[1], cv2.BORDER_CONSTANT)
    cv2.putText(view, name, (8, 24), 0, 0.8, (0, 0, 0), 2)
    return view


if __name__ == "__main__":
    rigs = {name: measure(name) for name in SEAMS}
    (ROOT / "rig.json").write_text(
        "{\n" + ",\n".join(f'"{k}": {json.dumps(v, separators=(",", ":"))}' for k, v in rigs.items()) + "\n}\n")
    if "--debug" in sys.argv:
        folder = Path(sys.argv[sys.argv.index("--debug") + 1])
        views = [draw(n, r, folder) for n, r in rigs.items()]
        views += [np.zeros_like(views[0])] * (15 - len(views))
        for i in range(3):
            cv2.imwrite(str(folder / f"rig-{i}.png"), cv2.resize(np.hstack(views[i * 5:i * 5 + 5]), None, fx=0.54, fy=0.54, interpolation=cv2.INTER_AREA))
    for name, rig in rigs.items():
        print(name, rig["eyes"], rig["ears"], rig["crown"])
