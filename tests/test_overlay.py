"""The desktop overlay hands the shader the same bytes the bridge sends a terminal.

overlay/Sources/BlackholeOverlay/Wire.swift is a second implementation of the
wire format, so it is held to the bridge's here. Needs the overlay built
(overlay/build.sh or `swift build -c release` in overlay/); skipped otherwise.
Run: python3 -m unittest discover -s tests
"""

import itertools
import json
import os
import subprocess
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import blackhole_instrument as bt  # noqa: E402

CANDIDATES = (
    os.path.join(ROOT, "overlay", ".build", "release", "BlackholeOverlay"),
    os.path.join(ROOT, "overlay", "BlackholeOverlay.app", "Contents", "MacOS", "BlackholeOverlay"),
)
BINARY = next((p for p in CANDIDATES if os.access(p, os.X_OK)), None)


def frames():
    fills = (0, 1, 15, 16, 17, 148, 249, 250)
    levels = (0, 1, 15, 16, 128, 254, 255)
    out = []
    for fill, burn, heat, tick in itertools.product(fills, levels, levels, (0, 1)):
        out.append({"fill": fill, "burn": burn, "heat": heat, "burn_from": 255 - burn,
                    "heat_from": heat ^ 0x5A, "kind": 0, "mag": 0, "age_half": 0, "tick": tick})
    for kind, mag, age in itertools.product((0, 1, 2), (0, 1, 2, 3), (0, 1, 7, 15)):
        out.append({"fill": 100, "burn": 31, "heat": 243, "burn_from": 0, "heat_from": 255,
                    "kind": kind, "mag": mag, "age_half": age, "tick": 1})
    return out


@unittest.skipUnless(BINARY, "overlay not built")
class OverlayWire(unittest.TestCase):
    def test_same_bytes_as_the_bridge(self):
        sent = frames()
        r = subprocess.run([BINARY, "--wire"], input=json.dumps(sent), capture_output=True,
                           text=True, timeout=20)
        self.assertEqual(r.returncode, 0, r.stderr)
        got = json.loads(r.stdout)
        self.assertEqual(len(got), len(sent))
        for f, g in zip(sent, got):
            nibbles = bt.pack_instrument(f["burn"], f["burn_from"], f["heat"], f["heat_from"],
                                         f["kind"], f["mag"], f["age_half"])
            self.assertEqual(g["cursor"], list(bt.cursor_rgb(f["fill"], f["tick"])), f)
            self.assertEqual(g["palette"], [[slot] + list(rgb) for slot, rgb in bt.palette_colors(nibbles)], f)

    def test_a_frame_survives_the_round_trip(self):
        f = {"fill": 148, "burn": 31, "heat": 77, "burn_from": 0, "heat_from": 255,
             "kind": 2, "mag": 3, "age_half": 4, "tick": 0}
        r = subprocess.run([BINARY, "--wire"], input=json.dumps([f]), capture_output=True, text=True, timeout=20)
        got = json.loads(r.stdout)[0]
        nibbles = [ch & 0xF for row in got["palette"] for ch in row[1:]]
        decoded = bt.unpack_instrument(nibbles)
        self.assertIsNotNone(decoded)
        self.assertEqual((decoded["burn_to"], decoded["heat_to"], decoded["kind"], decoded["mag"], decoded["age_half"]),
                         (31, 77, 2, 3, 4))


if __name__ == "__main__":
    unittest.main()


@unittest.skipUnless(BINARY, "overlay not built")
class OverlayTitles(unittest.TestCase):
    """A hole is drawn per running session, so the menu and the legend have to say
    whose it is. The names come from the desktop app's own session records."""

    def lookup(self, records, *ids):
        """records: (seconds ago the file was written, record) pairs."""
        import tempfile
        import time
        with tempfile.TemporaryDirectory() as root:
            folder = os.path.join(root, "account", "org")
            os.makedirs(folder)
            now = time.time()
            for i, (age, record) in enumerate(records):
                path = os.path.join(folder, "local_%d.json" % i)
                with open(path, "w") as f:
                    json.dump(record, f)
                os.utime(path, (now - age, now - age))
            with open(os.path.join(folder, "local_broken.json"), "w") as f:
                f.write("{not json")
            r = subprocess.run([BINARY, "--titles", root] + list(ids), capture_output=True, text=True, timeout=20)
            self.assertEqual(r.returncode, 0, r.stderr)
            return json.loads(r.stdout)

    A, B, C, D = ("11111111-1111-1111-1111-111111111111", "22222222-2222-2222-2222-222222222222",
                  "33333333-3333-3333-3333-333333333333", "44444444-4444-4444-4444-444444444444")

    def test_title_and_folder_come_from_the_session_record(self):
        a, b, c = self.A, self.B, self.C
        got = self.lookup([
            (10, {"cliSessionId": a, "title": "Fix the login bug", "cwd": "/Users/x/Projects/webapp"}),
            (20, {"cliSessionId": b, "title": "On/off toggle switch",
                  "cwd": "/Users/x/Library/Application Support/Claude/scratch-workspaces/u/v/scratch-2026-12-07-8ca87f"}),
            (30, {"cliSessionId": c, "title": "", "cwd": "/Users/x/Projects/untitled-thing"}),
            (40, {"cliSessionId": self.D, "title": "Someone else"}),
        ], a, b.upper(), c, "55555555-5555-5555-5555-555555555555")
        self.assertEqual(got["names"], {
            a: {"title": "Fix the login bug", "folder": "webapp"},
            b: {"title": "On/off toggle switch", "folder": None},       # a scratch folder's name says nothing
            c: {"title": "untitled-thing", "folder": None},             # no title yet: the folder stands in
        })
        self.assertIsNone(got["focused"])                                # no record says it was ever looked at

    def test_the_session_in_view_is_the_one_focused_last(self):
        import time
        ms = time.time() * 1000
        a, b, c = self.A, self.B, self.C
        records = [
            # b is the busy one, so its record is the newest file; a was looked at last.
            (2, {"cliSessionId": b, "title": "Busy", "lastFocusedAt": ms - 600_000}),
            (50, {"cliSessionId": a, "title": "In view", "lastFocusedAt": ms - 60_000}),
            (4000, {"cliSessionId": c, "title": "Old", "lastFocusedAt": ms - 5_000_000}),
        ]
        self.assertEqual(self.lookup(records, a, b, c)["focused"], a)
        # The session in view need not be one that has a hole: then no hole is the answer.
        got = self.lookup(records, b, c)
        self.assertEqual(got["focused"], a)
        self.assertEqual(sorted(got["names"]), [b, c])
