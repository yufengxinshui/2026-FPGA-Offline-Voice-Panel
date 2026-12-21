"""Self-tests for CSV-to-XDC validation."""

import csv
import tempfile
import unittest
from pathlib import Path

from gen_xdc import ROOT, configuration, generate, read_csv


class PinMapTests(unittest.TestCase):
    cfg = ROOT / "rtl/panel_config.svh"
    reference = ROOT / "constraints/official_lite_pins.csv"
    pinmap = ROOT / "constraints/pinmap.csv"

    def xdc(self, changes):
        rows = list(read_csv(self.pinmap))
        for signal, fields in changes.items():
            next(row for row in rows if row["signal"] == signal).update(fields)
        with tempfile.TemporaryDirectory() as scratch:
            csv_path = Path(scratch) / "pins.csv"
            with csv_path.open("w", encoding="utf-8", newline="") as stream:
                writer = csv.DictWriter(stream, rows[0].keys())
                writer.writeheader()
                writer.writerows(rows)
            return generate(csv_path, self.reference, configuration(self.cfg))

    def test_default_and_relocation(self):
        self.assertIn("[get_ports {clk}]", self.xdc({}))
        self.assertIn("PACKAGE_PIN K13", self.xdc({"ld_cs_n": {"pin": "K13", "position": "J5-25"}}))

    def test_duplicate(self):
        with self.assertRaisesRegex(ValueError, "duplicate"):
            self.xdc({"ld_sck": {"pin": "H20", "position": "J5-5"}})

    def test_illegal_pin(self):
        with self.assertRaisesRegex(ValueError, "unknown official pin"):
            self.xdc({"ld_cs_n": {"pin": "XX99"}})

    def test_wrong_direction(self):
        with self.assertRaisesRegex(ValueError, "bad signal/direction"):
            self.xdc({"ld_sdo": {"direction": "output"}})

    def test_wrong_header_position(self):
        with self.assertRaisesRegex(ValueError, "is J5-5"):
            self.xdc({"ld_cs_n": {"position": "J5-6"}})

    def test_wrong_voltage(self):
        with self.assertRaisesRegex(ValueError, "Bank 15"):
            self.xdc({"ld_cs_n": {"iostandard": "LVCMOS18"}})


if __name__ == "__main__":
    unittest.main()

