import argparse
import io
import sys
from pathlib import Path

import numpy as np
from PIL import Image

LEGACY_HEADER = 128
DX10_HEADER = 148
BC_FORMATS = {77: "BC3", 78: "BC3", 98: "BC7", 99: "BC7"}


def header_size(data):
    if data[:4] != b"DDS ":
        raise ValueError("Not a DDS file")
    if data[84:88] == b"DXT5":
        return LEGACY_HEADER
    if data[84:88] == b"DX10" and int.from_bytes(data[128:132], "little") in BC_FORMATS:
        return DX10_HEADER
    raise ValueError("Expected a DXT5, BC3 or BC7 DDS file")


def encode_level(image):
    buffer = io.BytesIO()
    image.save(buffer, "DDS", pixel_format="DXT5")
    return buffer.getvalue()[LEGACY_HEADER:]


def rebuild(original, colour_path, alpha_scale):
    """Write a plain DXT5 texture with the colours of colour_path and its alpha scaled by alpha_scale."""
    header = header_size(original)
    width, height = int.from_bytes(original[16:20], "little"), int.from_bytes(original[12:16], "little")
    mip_count = int.from_bytes(original[28:32], "little")
    image = Image.open(colour_path).convert("RGBA")
    if image.size != (width, height):
        raise ValueError("Colour source has different dimensions")
    pixels = np.asarray(image, dtype=float)
    pixels[..., 3] = np.clip(np.round(pixels[..., 3] * alpha_scale), 1, 255)
    image = Image.fromarray(pixels.astype("uint8"), "RGBA")
    payload = bytearray()
    for level in range(mip_count):
        size = max(1, width >> level), max(1, height >> level)
        payload += encode_level(image if level == 0 else image.resize(size, Image.BOX))
    if len(original) - header != len(payload):
        raise ValueError(f"Rebuilt mip chain has {len(payload)} bytes, expected {len(original) - header}")
    legacy_header = original[:84] + b"DXT5" + original[88:LEGACY_HEADER]
    return legacy_header + bytes(payload), pixels


def main():
    parser = argparse.ArgumentParser(description="Make a KC-390 glass texture translucent: plain DXT5 with the colours of a source texture and its alpha scaled.")
    parser.add_argument("--source", type=Path, required=True, help="DDS texture to replace; its size and mip count are kept")
    parser.add_argument("--colour", type=Path, help="Texture whose colours and alpha are used; defaults to --source")
    parser.add_argument("--alpha-scale", type=float, default=1.0, help="Factor applied to the alpha channel")
    parser.add_argument("--output", type=Path, required=True, help="New file; the source is never overwritten")
    arguments = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    options = parser.parse_args(arguments)
    if options.output.exists():
        raise FileExistsError(f"Refusing to overwrite {options.output}")
    original = options.source.read_bytes()
    updated, expected = rebuild(original, options.colour or options.source, options.alpha_scale)
    options.output.write_bytes(updated)
    result = np.asarray(Image.open(options.output).convert("RGBA"), dtype=float)
    for channel, name in enumerate("RGBA"):
        difference = abs(result[..., channel].mean() - expected[..., channel].mean())
        if difference > 6:
            raise ValueError(f"Channel {name} differs from the expected image by {difference:.1f} on average")
    print(f"PASS: {options.source.name}: DXT5 with alpha x{options.alpha_scale:g} (mean alpha {result[..., 3].mean():.0f}); size and {int.from_bytes(original[28:32], 'little')} mip levels kept")


if __name__ == "__main__":
    main()
