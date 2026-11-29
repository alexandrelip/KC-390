import argparse
import io
import sys
from pathlib import Path

from PIL import Image
import numpy as np

HEADER = 128


def encode_level(image):
    buffer = io.BytesIO()
    image.save(buffer, "DDS", pixel_format="DXT5")
    return buffer.getvalue()[HEADER:]


def rebuild(original, livery_path):
    if original[:4] != b"DDS " or original[84:88] != b"DXT5":
        raise ValueError("Expected a plain DXT5 DDS file to replace")
    mip_count = int.from_bytes(original[28:32], "little")
    image = Image.open(livery_path).convert("RGBA")
    if image.size != (int.from_bytes(original[16:20], "little"), int.from_bytes(original[12:16], "little")):
        raise ValueError("Livery texture has different dimensions")
    payload = bytearray()
    for level in range(mip_count):
        size = max(1, image.width >> level), max(1, image.height >> level)
        payload += encode_level(image if level == 0 else image.resize(size, Image.BOX))
    if len(original) - HEADER != len(payload):
        raise ValueError(f"Rebuilt mip chain has {len(payload)} bytes, expected {len(original) - HEADER}")
    return original[:HEADER] + bytes(payload)


def main():
    parser = argparse.ArgumentParser(description="Give a shared KC-390 glass texture the translucent look of the livery glass textures.")
    parser.add_argument("--source", type=Path, required=True, help="Shared plain DXT5 texture")
    parser.add_argument("--livery", type=Path, required=True, help="Livery texture with the same size")
    parser.add_argument("--output", type=Path, required=True, help="New file; the source is never overwritten")
    arguments = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    options = parser.parse_args(arguments)
    if options.output.exists():
        raise FileExistsError(f"Refusing to overwrite {options.output}")
    original = options.source.read_bytes()
    updated = rebuild(original, options.livery)
    options.output.write_bytes(updated)
    result = np.asarray(Image.open(options.output).convert("RGBA"), dtype=float)
    reference = np.asarray(Image.open(options.livery).convert("RGBA"), dtype=float)
    for channel, name in enumerate("RGBA"):
        difference = abs(result[..., channel].mean() - reference[..., channel].mean())
        if difference > 6:
            raise ValueError(f"Channel {name} differs from the livery texture by {difference:.1f} on average")
    print(f"PASS: {options.source.name}: translucent {options.livery.name} encoded as DXT5 with {int.from_bytes(original[28:32], 'little')} mip levels; legacy header and size kept")


if __name__ == "__main__":
    main()
