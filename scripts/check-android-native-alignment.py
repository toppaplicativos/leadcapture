#!/usr/bin/env python3
"""Static 16 KiB ELF/APK checks for a produced LeadCapture APK/AAB.
This does not build, sign or install anything; it does not prove runtime
compatibility. For AAB, also verify bundletool config and generated APKs.
"""
import argparse
import pathlib
import re
import struct
import zipfile

PAGE = 16 * 1024

def elf64_segments(data: bytes):
    if len(data) < 64 or data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        raise ValueError("not a little-endian ELF64 library")
    if struct.unpack_from("<H", data, 16)[0] != 3:
        raise ValueError("not an ELF shared object")
    machine = struct.unpack_from("<H", data, 18)[0]
    offset = struct.unpack_from("<Q", data, 32)[0]
    entsize, count = struct.unpack_from("<HH", data, 54)
    if entsize < 56 or not 1 <= count <= 4096 or offset + count * entsize > len(data):
        raise ValueError("invalid program header table")
    segments = []
    for i in range(count):
        kind, flags, p_offset, vaddr, _paddr, filesz, memsz, align = struct.unpack_from(
            "<IIQQQQQQ", data, offset + entsize*i
        )
        if kind == 1:
            if p_offset + filesz > len(data) or filesz > memsz:
                raise ValueError("invalid PT_LOAD segment")
            segments.append((p_offset, vaddr, align))
    if not segments:
        raise ValueError("no PT_LOAD segments")
    return machine, segments

def inspect(artifact: pathlib.Path):
    issues, libraries = [], []
    if artifact.suffix.lower() not in (".apk", ".aab"):
        raise ValueError("expected APK or AAB")
    with zipfile.ZipFile(artifact) as z, artifact.open("rb") as raw:
        seen = set()
        archs = set()
        for info in z.infolist():
            match = re.search(r"(?:^|/)lib/(arm64-v8a|x86_64)/[^/]+\.so$", info.filename)
            if not match:
                continue
            arch = match.group(1)
            if info.filename in seen:
                issues.append(f"{info.filename}: duplicate entry")
                continue
            seen.add(info.filename)
            archs.add(arch)
            try:
                if info.file_size > 300 * 1024 * 1024:
                    raise ValueError("library exceeds audit size limit")
                machine, segments = elf64_segments(z.read(info))
                if machine != {"arm64-v8a": 183, "x86_64": 62}[arch]:
                    raise ValueError("ELF machine does not match ABI")
                for offset, vaddr, align in segments:
                    if align < PAGE or align & (align - 1) or (offset-vaddr) % PAGE:
                        issues.append(f"{info.filename}: PT_LOAD alignment {align} / offset and address mismatch")
                if artifact.suffix.lower() == ".apk" and info.compress_type == zipfile.ZIP_STORED:
                    raw.seek(info.header_offset)
                    header = raw.read(30)
                    if len(header) != 30 or header[:4] != b"PK\x03\x04":
                        raise ValueError("invalid local ZIP header")
                    name_len, extra_len = struct.unpack_from("<HH", header, 26)
                    data_offset = info.header_offset + 30 + name_len + extra_len
                    if data_offset % PAGE:
                        issues.append(f"{info.filename}: APK uncompressed ZIP entry not 16 KiB aligned")
                libraries.append((info.filename, min(x[2] for x in segments)))
            except (ValueError, zipfile.BadZipFile, RuntimeError) as exc:
                issues.append(f"{info.filename}: {exc}")
        if "arm64-v8a" not in archs:
            issues.append("No arm64-v8a native library found; cannot confirm arm64 package.")
    return libraries, issues

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("artifact", type=pathlib.Path)
    args = p.parse_args()
    libs, issues = inspect(args.artifact)
    for name, align in libs:
        print(f"{name}: min PT_LOAD {align} bytes")
    for issue in issues:
        print(f"FAIL: {issue}")
    print(f"Static alignment: {len(libs)} ELF64 libraries, {len(issues)} issues.")
    print("Runtime, signing, bundletool configuration and final generated APK checks remain required.")
    return 1 if issues else 0

if __name__ == "__main__":
    raise SystemExit(main())
