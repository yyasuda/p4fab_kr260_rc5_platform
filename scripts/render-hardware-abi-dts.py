#!/usr/bin/env python3
import pathlib
import re
import sys


def fail(message: str) -> None:
    raise SystemExit(f"ERROR: {message}")


if len(sys.argv) != 4:
    fail("usage: render-hardware-abi-dts.py TEMPLATE DESCRIPTOR OUTPUT")

template_path = pathlib.Path(sys.argv[1])
descriptor_path = pathlib.Path(sys.argv[2])
output_path = pathlib.Path(sys.argv[3])

values: dict[str, str] = {}
for line in descriptor_path.read_text(encoding="utf-8").splitlines():
    if not line or line.startswith("#"):
        continue
    if "=" not in line:
        fail(f"malformed descriptor line: {line}")
    key, value = line.split("=", 1)
    if not key or not value or key in values:
        fail(f"empty or duplicate descriptor field: {key}")
    values[key] = value

required = {
    "hardware_abi",
    "pl_generation",
    "gem0_control_base",
    "gem0_fifo_status_base",
    "gem0_pause_config_base",
    "gem1_control_base",
    "gem1_fifo_status_base",
    "gem1_pause_config_base",
}
missing = sorted(required - values.keys())
if missing:
    fail(f"missing descriptor fields: {','.join(missing)}")

hex32 = re.compile(r"^0x[0-9A-Fa-f]{1,8}$")
for key in required - {"hardware_abi"}:
    if not hex32.fullmatch(values[key]):
        fail(f"invalid 32-bit value for {key}: {values[key]}")

text = template_path.read_text(encoding="utf-8")
if text.count("0x07d50003") != 2:
    fail("template generation marker count is not 2")

mapping = {
    "0x07d50003": values["pl_generation"].lower(),
    "a0003000": values["gem0_control_base"].lower().removeprefix("0x"),
    "a0004000": values["gem0_fifo_status_base"].lower().removeprefix("0x"),
    "a0005000": values["gem0_pause_config_base"].lower().removeprefix("0x"),
    "a0006000": values["gem1_control_base"].lower().removeprefix("0x"),
    "a0007000": values["gem1_fifo_status_base"].lower().removeprefix("0x"),
    "a0008000": values["gem1_pause_config_base"].lower().removeprefix("0x"),
}
expected_counts = {
    "a0003000": 3,
    "a0004000": 3,
    "a0005000": 2,
    "a0006000": 3,
    "a0007000": 3,
    "a0008000": 3,
}
for old, expected in expected_counts.items():
    if text.count(old) != expected:
        fail(f"template address marker count mismatch: {old}")
# VNP4 / Statistics platform nodes (08-6-5a-2).
# The hardware-validated RC5 DTB (08-5e-2c, 85fcf3af...) carries two syscon nodes for the
# VNP4 aperture and the Statistics block in addition to the template.  No kernel driver,
# runtime helper or tool references them (all access is by physical address through
# /dev/mem); they describe the PL address map in the device tree.  They are emitted only
# for the hardware ABIs listed here, i.e. those whose DTB with these nodes was validated on
# hardware.  Addresses and sizes come from the descriptor, never from constants, and other
# ABIs (DFX families, earlier generations) render exactly as before.
PLATFORM_NODE_ABIS = {"p4fab-kr260-five-port-mask9-nondfx-1mib-v1"}
if values["hardware_abi"] in PLATFORM_NODE_ABIS:
    node_fields = (
        "vnp4_physical_base",
        "vnp4_platform_aperture",
        "statistics_physical_base",
        "statistics_platform_aperture",
    )
    missing_nodes = [key for key in node_fields if key not in values]
    if missing_nodes:
        fail(f"missing descriptor fields: {','.join(missing_nodes)}")
    for key in node_fields:
        if not hex32.fullmatch(values[key]):
            fail(f"invalid 32-bit value for {key}: {values[key]}")
    if "p4fab-vnp4@" in text or "p4fab-statistics@" in text:
        fail("template already contains a VNP4/Statistics platform node")
    anchor = "\t\tranges;\n\t\tphandle = <0x38>;\n\n\t\tp4fab-gem0-fifo-status@a0004000 {"
    if text.count(anchor) != 1:
        fail("template /axi platform-node anchor is not unique")

    def platform_node(name: str, compatible: str, base_key: str, size_key: str) -> str:
        base = values[base_key].lower()
        return (
            f"\t\t{name}@{base.removeprefix('0x')} {{\n"
            '\t\t\tstatus = "okay";\n'
            "\t\t\treg-io-width = <0x04>;\n"
            f"\t\t\treg = <0x00 {base} 0x00 {values[size_key].lower()}>;\n"
            f'\t\t\tcompatible = "{compatible}\\0syscon";\n'
            "\t\t};\n\n"
        )

    nodes = platform_node("p4fab-vnp4", "p4fab,vnp4-05e1", "vnp4_physical_base", "vnp4_platform_aperture")
    nodes += platform_node(
        "p4fab-statistics", "p4fab,statistics-05e1", "statistics_physical_base", "statistics_platform_aperture"
    )
    head, tail = anchor.split("\t\tp4fab-gem0-fifo-status@", 1)
    text = text.replace(anchor, head + nodes + "\t\tp4fab-gem0-fifo-status@" + tail, 1)

for old, new in mapping.items():
    # A non-DFX family may intentionally retain the template address.  The
    # marker-count guard above proves that every expected occurrence exists;
    # old == new is therefore a valid no-op rather than an unrendered marker.
    text = text.replace(old, new)

root_marker = "/ {\n"
if text.count(root_marker) != 1:
    fail("DTS root marker is not unique")
identity = (
    root_marker
    + f'\tp4fab,hardware-abi = "{values["hardware_abi"]}";\n'
    + f'\tp4fab,pl-generation = <{values["pl_generation"].lower()}>;\n'
)
text = text.replace(root_marker, identity, 1)

for old, new in mapping.items():
    if old != new and old in text:
        fail(f"old ABI marker remains: {old}")
output_path.parent.mkdir(parents=True, exist_ok=True)
output_path.write_text(text, encoding="utf-8")
