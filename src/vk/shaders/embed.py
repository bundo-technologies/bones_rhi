#!/usr/bin/env python3
"""Rewrite the embedded SPIR-V arrays in ../device.c from the compiled .spv.

Run through the Makefile next to this file:

    make -C src/vk/shaders embed

The arrays are plain uint32 word lists, so the substitution stays readable in
the C file and the build needs no shader compiler.
"""

import re
import pathlib

HERE = pathlib.Path(__file__).resolve().parent
DEVICE = HERE.parent / "device.c"

ARRAYS = {
    "bvk_vert_spv": HERE / "build" / "quad.vert.spv",
    "bvk_frag_spv": HERE / "build" / "quad.frag.spv",
    "bvk_frag_solid_spv": HERE / "build" / "solid.frag.spv",
}


def words(path):
    data = path.read_bytes()
    assert len(data) % 4 == 0, f"{path} is not a word multiple"
    return [int.from_bytes(data[i:i + 4], "little") for i in range(0, len(data), 4)]


def body(path):
    out = []
    values = words(path)
    for i in range(0, len(values), 6):
        chunk = values[i:i + 6]
        out.append("    " + " ".join("0x%08xu," % w for w in chunk))
    return "\n".join(out)


def replace(source, name, path):
    pattern = re.compile(
        r"(static\s+const\s+uint32_t\s+" + name + r"\[\]\s*=\s*\{\n)(.*?)(\n\};)",
        re.S,
    )
    match = pattern.search(source)
    if match is None:
        raise SystemExit(f"{name} not found in {DEVICE}")
    return source[:match.start(2)] + "\n" + body(path) + source[match.end(2):]


def main():
    source = DEVICE.read_text()
    for name, path in ARRAYS.items():
        source = replace(source, name, path)
    DEVICE.write_text(source)
    print("device.c: embedded", len(ARRAYS), "shaders")


if __name__ == "__main__":
    main()
