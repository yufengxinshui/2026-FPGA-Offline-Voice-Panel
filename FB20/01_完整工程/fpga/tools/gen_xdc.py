"""Validate a DaVinci Lite pin map and generate constraints and optional RTL ports."""

import argparse
import csv
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASE_PORTS = dict.fromkeys(("clk", "sys_rst_n", "key0_n", "ld_sdo", "ld_irq_n", "fan_tach"), "input")
BASE_PORTS.update(dict.fromkeys(("ld_cs_n", "ld_sck", "ld_sdi", "ld_rst_n", "lcd_cs", "lcd_sck",
                                 "lcd_sid", "lcd_rst_n", "light_pwm", "fan_pwm", "relay_enable",
                                 "buzzer_enable", "debug_uart_tx", "oled_dc", "web_tx"), "output"))
BASE_PORTS.update({"iic_scl": "inout", "iic_sda": "inout"})
BASE_PORTS.update({f"keypad_row[{i}]": "output" for i in range(4)})
BASE_PORTS.update({f"keypad_col_n[{i}]": "input" for i in range(4)})
OPTION_PORTS = {
    "PANEL_CARRIER_STBY_PIN": {"driver_stby": "output"},
    "PANEL_RTC_SEPARATE_PINS": {"rtc_scl": "inout", "rtc_sda": "inout"},
    "PANEL_FAN_AUX_PIN": {"fan_aux": "output"},
    "PANEL_FAN_STBY_PIN": {"fan_stby": "output"},
}


def read_csv(path):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        yield from csv.DictReader(stream)


def read_defines(path):
    return dict(re.findall(r"(?m)^`define (PANEL_\w+)[ \t]+([^/\r\n]+)",
                           path.read_text(encoding="utf-8-sig")))


def value(defines, name):
    name = "PANEL_" + name
    try:
        literal = defines[name].strip().replace("_", "")
        match = re.fullmatch(r"[0-9]+'([hdb])([0-9A-Fa-f]+)", literal)
        if match:
            return int(match[2], {"h": 16, "d": 10, "b": 2}[match[1]])
        return int(literal)
    except (KeyError, ValueError) as error:
        raise ValueError(f"{name}: expected a literal integer") from error


def configuration(config):
    defines = read_defines(config)

    def integer(name, minimum, maximum):
        number = value(defines, name)
        if not minimum <= number <= maximum:
            raise ValueError(f"PANEL_{name} must be in {minimum}..{maximum}")
        return number

    integer("LCD_MODE", 2, 2)  # Independent OLED-only board interface
    integer("CLK_HZ", 50_000_000, 50_000_000)
    integer("FAN_LEVELS", 2, 3)
    for name in ("RELAY_ACTIVE_HIGH", "BUZZER_ACTIVE_HIGH", "LIGHT_PWM_ACTIVE_HIGH",
                 "FAN_PWM_ACTIVE_HIGH", "KEY_ACTIVE_LOW", "KEY0_ACTIVE_LOW",
                 "LD_RST_ACTIVE_LOW", "LD_IRQ_ACTIVE_LOW", "BUZZER_PASSIVE",
                 "FAN_DIR_HIGH", "FAN_STBY_ACTIVE_HIGH", "LD_CPOL", "LD_CPHA", "LD_USE_IRQ",
                 "ENABLE_TUNING"):
        integer(name, 0, 1)
    for name in ("LIGHT_DUTY", "FAN2_DUTY", "FAN3_DUTY"):
        table = re.fullmatch(r"{\s*8'd(\d+)\s*,\s*8'd(\d+)\s*,\s*8'd(\d+)\s*,\s*8'd0\s*}",
                             defines.get("PANEL_" + name, "").strip())
        if table is None or any(int(level) > 100 for level in table.groups()):
            raise ValueError(f"PANEL_{name} needs three bounded percentages and a 0% off entry")
    for name in ("QUIET_MS", "PARAM_MS"):
        integer(name, 1, 8191)
    for name in ("MANUAL_LOCK_MS", "CONFIRM_MS", "UI_MS"):
        integer(name, 1, 16383)
    integer("SCENE_STEP_MS", 1, 10000)
    integer("LCD_REFRESH_MS", 0, 5000)
    integer("PWM_HZ", 20_000, 500_000)
    integer("KEY_DEBOUNCE_FRAMES", 2, 8)
    if 4 * (value(defines, "KEY_DEBOUNCE_FRAMES") + 1) * 200 > value(defines, "KEY_ROW_HZ"):
        raise ValueError("Keypad scan/debounce may exceed 5 ms")
    for name in ("KEY_ROWS", "KEY_COLS"):
        mapping = integer(name, 0, 255)
        if {(mapping >> (2 * i)) & 3 for i in range(4)} != {0, 1, 2, 3}:
            raise ValueError(f"PANEL_{name} must be a permutation of the four pins")
    page_size = integer("EEPROM_PAGE_BYTES", 12, 256)
    capacity = integer("EEPROM_BYTES", 64, 65536)
    pages = [integer(name, 0, capacity - page_size) for name in
             ("SCENE_PAGE_A", "SCENE_PAGE_B", "TIMER_PAGE_A", "TIMER_PAGE_B", "TUNE_PAGE")]
    if len(set(pages)) != len(pages) or any(page % page_size for page in pages):
        raise ValueError("EEPROM records need distinct, aligned pages within capacity")
    integer("LD_GAIN", 16, 85)
    integer("LD_SENSITIVITY", 10, 40)
    integer("LD_SPI_HZ", 1_000, 5_000_000)
    integer("LD_POLL_MS", 1, 1000)
    integer("RTC_TYPE", 0, 1)
    if value(defines, "LD_PROFILE_MHZ") not in (22, 24):
        raise ValueError("PANEL_LD_PROFILE_MHZ must select a supplied profile (22 or 24)")
    return {
        "PANEL_CARRIER_STBY_PIN": bool(int(defines.get("PANEL_CARRIER_STBY", "0"))),
        "key_active_low": bool(value(defines, "KEY_ACTIVE_LOW")),
        "irq_active_low": bool(value(defines, "LD_IRQ_ACTIVE_LOW")),
        "PANEL_RTC_SEPARATE_PINS": bool(integer("RTC_SPLIT_BUS", 0, 1)),
        "PANEL_FAN_AUX_PIN": integer("FAN_DRIVE_MODE", 0, 2) != 0,
        "PANEL_FAN_STBY_PIN": bool(integer("FAN_HAS_STBY", 0, 1)),
    }


def generate(pinmap, official, options):
    official_pins = {row["pin"]: row for row in read_csv(official)}
    expected = BASE_PORTS.copy()
    all_ports = BASE_PORTS.copy()
    for flag, pins in OPTION_PORTS.items():
        all_ports.update(pins)
        if options[flag]:
            expected.update(pins)
    seen, used_pads = set(), set()
    lines = ["# Generated by tools/gen_xdc.py from pinmap.csv."]
    columns = {"signal", "direction", "pin", "position", "iostandard", "pullup", "drive", "slew", "note"}
    for row_number, row in enumerate(read_csv(pinmap), 2):
        if set(row) != columns or None in row.values():
            raise ValueError(f"line {row_number}: expected nine pinmap columns")
        signal, direction, pin, position, standard, pull, drive, slew = (
            row[col].strip() for col in ("signal", "direction", "pin", "position", "iostandard",
                                         "pullup", "drive", "slew"))
        if signal not in all_ports or direction != all_ports[signal]:
            raise ValueError(f"line {row_number}: bad signal/direction {signal} / {direction}")
        if signal in seen or pin in used_pads:
            raise ValueError(f"line {row_number}: duplicate signal or FPGA pin {signal} / {pin}")
        if pin not in official_pins:
            raise ValueError(f"line {row_number}: unknown official pin {pin}")
        reference = official_pins[pin]
        if position != reference["position"]:
            raise ValueError(f"line {row_number}: {pin} is {reference['position']}, not {position}")
        if reference["capability"] != "gpio" and (
                direction != reference["capability"] or signal != reference["fixed_signal"]):
            raise ValueError(f"line {row_number}: wrong assignment for onboard {position}")
        if standard != "LVCMOS33":
            raise ValueError(f"line {row_number}: Bank {reference['bank']} in this board profile expects 3.3 V LVCMOS33")
        if pull not in ("", "FALSE", "TRUE", "AUTO") or pull in ("TRUE", "AUTO") and direction == "output":
            raise ValueError(f"line {row_number}: invalid pullup for {direction}")
        pull_type = "PULLUP"
        if pull == "AUTO":
            if signal.startswith("keypad_col_n["):
                pull_type = "PULLUP" if options["key_active_low"] else "PULLDOWN"
            elif signal == "ld_irq_n":
                pull_type = "PULLUP" if options["irq_active_low"] else "PULLDOWN"
            else:
                raise ValueError(f"line {row_number}: AUTO pull is for keypad columns or LD IRQ")
            pull = "TRUE"
        if direction == "input" and (drive or slew):
            raise ValueError(f"line {row_number}: DRIVE and SLEW apply to driven pads")
        if drive not in ("", "4", "8", "12", "16") or slew not in ("", "SLOW", "FAST"):
            raise ValueError(f"line {row_number}: invalid DRIVE/SLEW")
        seen.add(signal)
        used_pads.add(pin)
        if signal in expected:
            properties = f"PACKAGE_PIN {pin} IOSTANDARD {standard}"
            for key, setting in ((pull_type, pull), ("DRIVE", drive), ("SLEW", slew)):
                if setting:
                    properties += f" {key} {setting}"
            lines.append(f"set_property -dict {{{properties}}} [get_ports {{{signal}}}]")
    if expected.keys() - seen:
        raise ValueError("missing pin assignments: " + ", ".join(sorted(expected.keys() - seen)))
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=ROOT / "rtl/panel_config.svh")
    parser.add_argument("--pinmap", type=Path, default=ROOT / "constraints/pinmap.csv")
    parser.add_argument("--official", type=Path, default=ROOT / "constraints/official_lite_pins.csv")
    parser.add_argument("--out", type=Path, default=ROOT / "constraints/board_pins.xdc")
    parser.add_argument("--options", type=Path, default=ROOT / "rtl/board_options.svh")
    args = parser.parse_args()
    try:
        options = configuration(args.config)
        xdc = generate(args.pinmap, args.official, options)
    except (ValueError, KeyError) as error:
        parser.exit(1, f"Configuration error: {error}\n")
    args.out.write_text(xdc, encoding="ascii")
    options_text = ["// 由 tools/gen_xdc.py 生成；修改配置请编辑 panel_config.svh，避免重新生成后丢失修改。"]
    options_text.extend("`define " + option for option in OPTION_PORTS if options[option])
    args.options.write_text("\n".join(options_text) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()

