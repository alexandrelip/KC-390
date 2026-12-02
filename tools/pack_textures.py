import argparse
import hashlib
import shutil
import zipfile
from pathlib import Path

MAX_ZIP_BYTES = 95 * 1024 * 1024  # stay safely under GitHub's 100 MB per-file limit
COMPRESS_LEVEL = 6


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def verify_zip(zip_path: Path, expected: dict[str, tuple[int, str]]) -> None:
    if zip_path.stat().st_size > MAX_ZIP_BYTES:
        raise ValueError(f"{zip_path.name} exceeds 95 MB ({zip_path.stat().st_size / (1024 * 1024):.1f} MB)")
    with zipfile.ZipFile(zip_path, "r") as zf:
        bad = zf.testzip()
        if bad is not None:
            raise ValueError(f"Corrupt entry {bad} in {zip_path}")
        names = set(zf.namelist())
        if names != set(expected):
            raise ValueError(f"Zip entry mismatch in {zip_path}: missing={set(expected) - names}, extra={names - set(expected)}")
        for name, (size, digest) in expected.items():
            raw = zf.read(name)
            if len(raw) != size or sha256_bytes(raw) != digest:
                raise ValueError(f"Hash mismatch for {name} inside {zip_path}")


def pack_textures(root: Path, remove_loose: bool) -> dict:
    tex_dir = root / "Textures"
    dds_files = sorted(p for p in tex_dir.iterdir() if p.is_file() and p.suffix.lower() == ".dds")
    if not dds_files:
        raise ValueError(f"No loose .dds files found in {tex_dir}")
    zip_path = tex_dir / "KC-390.zip"
    temp_zip = tex_dir / "KC-390.zip.tmp"
    expected = {}
    orig_bytes = 0
    with zipfile.ZipFile(temp_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=COMPRESS_LEVEL) as zf:
        for f in dds_files:
            raw = f.read_bytes()
            orig_bytes += len(raw)
            expected[f.name] = (len(raw), sha256_bytes(raw))
            zf.writestr(f.name, raw)
    verify_zip(temp_zip, expected)
    temp_zip.replace(zip_path)
    if remove_loose:
        for f in dds_files:
            f.unlink()
    comp_bytes = zip_path.stat().st_size
    print(f"PASS: Textures/KC-390.zip: {len(dds_files)} DDS files, {orig_bytes / (1024 * 1024):.1f} MB -> {comp_bytes / (1024 * 1024):.1f} MB")
    return {"files": len(dds_files), "orig_bytes": orig_bytes, "zip_bytes": comp_bytes}


def pack_liveries(root: Path, remove_loose: bool) -> list[dict]:
    liv_root = root / "Liveries" / "KC-390"
    folders = sorted(p for p in liv_root.iterdir() if p.is_dir())
    if not folders:
        raise ValueError(f"No livery folders found in {liv_root}")
    results = []
    for folder in folders:
        files = sorted(
            p for p in folder.iterdir()
            if p.is_file() and p.suffix.lower() in (".dds", ".lua")
        )
        if not any(f.name.lower() == "description.lua" for f in files):
            raise ValueError(f"Missing description.lua in {folder}")
        zip_path = liv_root / f"{folder.name}.zip"
        temp_zip = liv_root / f"{folder.name}.zip.tmp"
        expected = {}
        orig_bytes = 0
        with zipfile.ZipFile(temp_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=COMPRESS_LEVEL) as zf:
            for f in files:
                raw = f.read_bytes()
                orig_bytes += len(raw)
                expected[f.name] = (len(raw), sha256_bytes(raw))
                zf.writestr(f.name, raw)
        verify_zip(temp_zip, expected)
        temp_zip.replace(zip_path)
        if remove_loose:
            shutil.rmtree(folder)
        comp_bytes = zip_path.stat().st_size
        print(f"PASS: Liveries/KC-390/{zip_path.name}: {len(files)} files, {orig_bytes / (1024 * 1024):.1f} MB -> {comp_bytes / (1024 * 1024):.1f} MB")
        results.append({"livery": folder.name, "files": len(files), "orig_bytes": orig_bytes, "zip_bytes": comp_bytes})
    return results


def main():
    parser = argparse.ArgumentParser(description="Pack KC-390 Textures and Liveries into DCS-native .zip archives.")
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--keep-loose", action="store_true", help="Keep original loose files after creating verified zips")
    options = parser.parse_args()
    remove_loose = not options.keep_loose
    tex = pack_textures(options.root, remove_loose)
    livs = pack_liveries(options.root, remove_loose)
    total_orig = tex["orig_bytes"] + sum(r["orig_bytes"] for r in livs)
    total_zip = tex["zip_bytes"] + sum(r["zip_bytes"] for r in livs)
    print(f"TOTAL: {total_orig / (1024 * 1024):.1f} MB -> {total_zip / (1024 * 1024):.1f} MB ({len(livs) + 1} zips)")


if __name__ == "__main__":
    main()
