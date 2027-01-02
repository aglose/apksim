#!/usr/bin/env python3
"""Pure-Python inspector for iOS app bundles (.ipa, .app directory, .app.zip).

Parses Info.plist (XML and Apple binary plist via stdlib plistlib) and Mach-O
executables (thin 32/64-bit, universal FAT and FAT64) with zip-slip and symlink
traversal protection. Classifies the recommended apksim iOS backend:
  - coresim     (Diet Headless CoreSimulator for iphonesimulator builds)
  - uikitmac    (Single-process Apple Silicon iOS-on-Mac for unencrypted arm64 device .ipa)
  - unsupported (FairPlay encrypted, missing arm64, or non-iOS binary)
"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import posixpath
import stat
import struct
import sys
import zipfile
import zlib

MH_MAGIC = 0xFEEDFACE
MH_CIGAM = 0xCEFAEDFE
MH_MAGIC_64 = 0xFEEDFACF
MH_CIGAM_64 = 0xCFFAEDFE
FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA
FAT_MAGIC_64 = 0xCAFEBABF
FAT_CIGAM_64 = 0xBFBAFECA

MAX_FAT_ARCHES = 64
MAX_LOAD_COMMANDS = 4096
MAX_PLIST_BYTES = 4 << 20
MAX_SYMLINK_BYTES = 4096
MAX_EXECUTABLE_BYTES = 1 << 30

CPU_TYPE_X86 = 0x00000007
CPU_TYPE_X86_64 = 0x01000007
CPU_TYPE_ARM = 0x0000000C
CPU_TYPE_ARM64 = 0x0100000C

CPU_SUBTYPE_ARM64E = 2

LC_VERSION_MIN_IPHONEOS = 0x25
LC_ENCRYPTION_INFO = 0x21
LC_ENCRYPTION_INFO_64 = 0x2C
LC_BUILD_VERSION = 0x32

PLATFORM_NAMES = {
    1: "macos",
    2: "device",
    3: "tvos",
    4: "watchos",
    5: "bridgeos",
    6: "maccatalyst",
    7: "simulator",
    8: "tvos-simulator",
    9: "watchos-simulator",
    10: "driverkit",
    11: "visionos",
    12: "visionos-simulator",
}


def is_ios_bundle_path(path):
    """Return True if path looks like an iOS bundle (.ipa, .app.zip, or .app)."""
    low = str(path).rstrip("/").lower()
    return low.endswith(".ipa") or low.endswith(".app.zip") or low.endswith(".app")


def _arch_name(cpu_type, cpu_subtype):
    if cpu_type == CPU_TYPE_ARM64:
        return "arm64e" if (cpu_subtype & 0x00FFFFFF) == CPU_SUBTYPE_ARM64E else "arm64"
    if cpu_type == CPU_TYPE_X86_64:
        return "x86_64"
    if cpu_type == CPU_TYPE_ARM:
        return "armv7"
    if cpu_type == CPU_TYPE_X86:
        return "i386"
    return f"unknown(0x{cpu_type:x})"


def _format_version(packed):
    if not packed:
        return None
    major = (packed >> 16) & 0xFFFF
    minor = (packed >> 8) & 0xFF
    patch = packed & 0xFF
    return f"{major}.{minor}.{patch}" if patch else f"{major}.{minor}"


def validate_zip_member_name(name):
    """Validate a ZIP entry path against zip-slip / path traversal attacks."""
    if not name or "\x00" in name:
        raise ValueError(f"unsafe ZIP entry name: {name!r}")
    if name.startswith(("/", "\\")):
        raise ValueError(f"ZIP entry uses absolute path: {name!r}")
    if "\\" in name:
        raise ValueError(f"ZIP entry contains backslash: {name!r}")
    parts = name.split("/")
    if parts and ":" in parts[0]:
        raise ValueError(f"ZIP entry contains drive prefix: {name!r}")
    depth = 0
    for part in parts:
        if part in ("", "."):
            continue
        if part == "..":
            raise ValueError(f"ZIP entry escapes archive root: {name!r}")
        depth += 1
    return posixpath.normpath(name)


def _read_bounded(f, limit, what):
    data = f.read(limit + 1)
    if len(data) > limit:
        raise ValueError(f"{what} is larger than {limit} bytes")
    return data


def _read_zip_member(zf, member, limit):
    """Read one ZIP member; every way zipfile fails on a damaged or encrypted one becomes a ValueError."""
    info = member if isinstance(member, zipfile.ZipInfo) else zf.getinfo(member)
    if info.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
        raise ValueError(f"ZIP entry {info.filename!r} uses unsupported compression method {info.compress_type}")
    try:
        with zf.open(info, "r") as f:
            return _read_bounded(f, limit, f"ZIP entry {info.filename!r}")
    except (EOFError, RuntimeError, zlib.error) as exc:
        raise ValueError(f"cannot read ZIP entry {info.filename!r}: {exc}") from exc


def _open_zip(path):
    try:
        return zipfile.ZipFile(path, "r")
    except NotImplementedError as exc:
        raise ValueError(f"cannot read ZIP archive: {exc}") from exc


def validate_zip_entries(zf):
    """Validate every entry in a ZipFile for path traversal and escaping symlinks."""
    seen = set()
    for info in zf.infolist():
        validate_zip_member_name(info.filename)
        mode = (info.external_attr >> 16) & 0xFFFF
        if stat.S_ISLNK(mode):
            target = _read_zip_member(zf, info, MAX_SYMLINK_BYTES).decode("utf-8", errors="replace").strip()
            if not target or "\x00" in target or target.startswith(("/", "\\")):
                raise ValueError(f"ZIP symlink {info.filename!r} points to absolute target {target!r}")
            parent = posixpath.dirname(info.filename.rstrip("/"))
            resolved = posixpath.normpath(posixpath.join(parent, target)) if parent else posixpath.normpath(target)
            if resolved == ".." or resolved.startswith("../"):
                raise ValueError(f"ZIP symlink {info.filename!r} escapes archive root: {target!r}")
        if info.filename in seen:
            raise ValueError(f"duplicate ZIP entry: {info.filename!r}")
        seen.add(info.filename)


def safe_extract_zip(zip_path, dest_dir):
    """Safely extract an .ipa or .app.zip archive into dest_dir with zip-slip checks."""
    dest_root = os.path.realpath(str(dest_dir))
    os.makedirs(dest_root, exist_ok=True)
    with zipfile.ZipFile(zip_path, "r") as zf:
        validate_zip_entries(zf)
        for info in zf.infolist():
            rel = info.filename.rstrip("/")
            if not rel:
                continue
            target = os.path.realpath(os.path.join(dest_root, rel))
            if target != dest_root and not target.startswith(dest_root + os.sep):
                raise ValueError(f"ZIP entry escapes destination: {info.filename!r}")
            mode = (info.external_attr >> 16) & 0xFFFF
            if info.is_dir():
                os.makedirs(target, exist_ok=True)
            elif stat.S_ISLNK(mode):
                link_target = zf.read(info).decode("utf-8")
                resolved_link = os.path.realpath(os.path.join(os.path.dirname(target), link_target))
                if resolved_link != dest_root and not resolved_link.startswith(dest_root + os.sep):
                    raise ValueError(f"ZIP symlink escapes destination: {info.filename!r} -> {link_target!r}")
                os.makedirs(os.path.dirname(target), exist_ok=True)
                if os.path.lexists(target):
                    os.unlink(target)
                os.symlink(link_target, target)
            else:
                os.makedirs(os.path.dirname(target), exist_ok=True)
                with zf.open(info, "r") as src, open(target, "wb") as dst:
                    while True:
                        chunk = src.read(65536)
                        if not chunk:
                            break
                        dst.write(chunk)
                perm = mode & 0o777
                if perm:
                    os.chmod(target, perm)
    return dest_root


def _parse_macho_slice(buf, offset, size, dt_platform_name=None):
    end = offset + size
    if offset < 0 or size < 28 or end > len(buf):
        raise ValueError("truncated Mach-O slice")
    magic_be, = struct.unpack_from(">I", buf, offset)
    magic_le, = struct.unpack_from("<I", buf, offset)
    if magic_le == MH_MAGIC_64:
        endian, is64 = "<", True
    elif magic_be == MH_MAGIC_64:
        endian, is64 = ">", True
    elif magic_le == MH_MAGIC:
        endian, is64 = "<", False
    elif magic_be == MH_MAGIC:
        endian, is64 = ">", False
    else:
        raise ValueError(f"unsupported Mach-O slice magic 0x{magic_be:08x}")

    header_size = 32 if is64 else 28
    if offset + header_size > end:
        raise ValueError("truncated Mach-O header")
    cpu_type, cpu_subtype, _filetype, ncmds, sizeofcmds, _flags = struct.unpack_from(
        endian + "IIIIII", buf, offset + 4
    )
    if ncmds > MAX_LOAD_COMMANDS:
        raise ValueError(f"excessive Mach-O load commands: {ncmds}")
    cmd_start = offset + header_size
    cmd_end = cmd_start + sizeofcmds
    if cmd_end > end:
        raise ValueError("Mach-O load commands extend past end of slice")

    arch = _arch_name(cpu_type, cpu_subtype)
    platform = None
    platform_id = None
    min_os = None
    sdk = None
    cryptid = 0
    has_version_min_iphoneos = False

    pos = cmd_start
    for _ in range(ncmds):
        if pos + 8 > cmd_end:
            raise ValueError("truncated Mach-O load command header")
        cmd, cmdsize = struct.unpack_from(endian + "II", buf, pos)
        if cmdsize < 8 or pos + cmdsize > cmd_end:
            raise ValueError(f"invalid Mach-O load command size {cmdsize}")

        if cmd == LC_BUILD_VERSION:
            if cmdsize < 24:
                raise ValueError("truncated LC_BUILD_VERSION")
            plat, minos_v, sdk_v, _ntools = struct.unpack_from(endian + "IIII", buf, pos + 8)
            platform_id = plat
            platform = PLATFORM_NAMES.get(plat, f"unknown({plat})")
            min_os = _format_version(minos_v)
            sdk = _format_version(sdk_v)
        elif cmd == LC_VERSION_MIN_IPHONEOS:
            if cmdsize < 16:
                raise ValueError("truncated LC_VERSION_MIN_IPHONEOS")
            ver_v, sdk_v = struct.unpack_from(endian + "II", buf, pos + 8)
            has_version_min_iphoneos = True
            if min_os is None:
                min_os = _format_version(ver_v)
            if sdk is None:
                sdk = _format_version(sdk_v)
        elif cmd in (LC_ENCRYPTION_INFO, LC_ENCRYPTION_INFO_64):
            min_enc_size = 24 if cmd == LC_ENCRYPTION_INFO_64 else 20
            if cmdsize < min_enc_size:
                raise ValueError("truncated LC_ENCRYPTION_INFO")
            _cryptoff, _cryptsize, cid = struct.unpack_from(endian + "III", buf, pos + 8)
            if cid != 0:
                cryptid = cid

        pos += cmdsize

    if platform is None:
        if has_version_min_iphoneos:
            if arch in ("x86_64", "i386") or (dt_platform_name or "").lower() == "iphonesimulator":
                platform = "simulator"
            else:
                platform = "device"
        elif (dt_platform_name or "").lower() == "iphonesimulator":
            platform = "simulator"
        elif (dt_platform_name or "").lower() == "iphoneos":
            platform = "device"
        else:
            platform = "unknown"

    return {
        "arch": arch,
        "cpuType": cpu_type,
        "cpuSubtype": cpu_subtype,
        "platform": platform,
        "platformId": platform_id,
        "minOs": min_os,
        "sdk": sdk,
        "encrypted": cryptid != 0,
        "cryptid": cryptid,
    }


def parse_macho(data, dt_platform_name=None):
    """Parse a thin or universal (FAT / FAT64) Mach-O executable from bytes."""
    if len(data) < 8:
        raise ValueError("executable is too small to be a Mach-O binary")
    magic_be, = struct.unpack_from(">I", data, 0)
    magic_le, = struct.unpack_from("<I", data, 0)

    is_fat = False
    slices = []

    if magic_be in (FAT_MAGIC, FAT_MAGIC_64) or magic_le in (FAT_MAGIC, FAT_MAGIC_64):
        is_fat = True
        if magic_be in (FAT_MAGIC, FAT_MAGIC_64):
            endian = ">"
            is_fat64 = (magic_be == FAT_MAGIC_64)
        else:
            endian = "<"
            is_fat64 = (magic_le == FAT_MAGIC_64)
        nfat, = struct.unpack_from(endian + "I", data, 4)
        if nfat == 0 or nfat > MAX_FAT_ARCHES:
            raise ValueError(f"invalid Mach-O FAT architecture count: {nfat}")
        entry_fmt = endian + ("IIQQII" if is_fat64 else "IIIII")
        entry_size = struct.calcsize(entry_fmt)
        if 8 + nfat * entry_size > len(data):
            raise ValueError("truncated Mach-O FAT header")
        for i in range(nfat):
            fields = struct.unpack_from(entry_fmt, data, 8 + i * entry_size)
            slice_off, slice_size = fields[2], fields[3]
            if slice_off + slice_size > len(data):
                raise ValueError(f"Mach-O FAT slice {i} extends past end of file")
            slices.append(_parse_macho_slice(data, slice_off, slice_size, dt_platform_name))
    elif magic_le in (MH_MAGIC, MH_MAGIC_64) or magic_be in (MH_MAGIC, MH_MAGIC_64):
        slices.append(_parse_macho_slice(data, 0, len(data), dt_platform_name))
    else:
        raise ValueError(f"not a Mach-O binary (magic 0x{magic_be:08x})")

    architectures = []
    platforms = []
    for s in slices:
        if s["arch"] not in architectures:
            architectures.append(s["arch"])
        if s["platform"] not in platforms:
            platforms.append(s["platform"])

    return {
        "isFat": is_fat,
        "slices": slices,
        "architectures": architectures,
        "platforms": platforms,
        "encrypted": any(s["encrypted"] for s in slices),
    }


def _find_app_root_in_zip(zf, fmt):
    """Return (app_prefix, bundle_name) like ('Payload/Foo.app/', 'Foo.app')."""
    candidates = []
    for name in zf.namelist():
        if name.startswith("__MACOSX/") or not name.endswith("/Info.plist"):
            continue
        parts = name.split("/")
        if fmt == "ipa":
            if len(parts) == 3 and parts[0] == "Payload" and parts[1].endswith(".app"):
                candidates.append((f"{parts[0]}/{parts[1]}/", parts[1]))
        else:
            if len(parts) == 2 and parts[0].endswith(".app"):
                candidates.append((f"{parts[0]}/", parts[0]))
            elif len(parts) == 3 and parts[1].endswith(".app"):
                candidates.append((f"{parts[0]}/{parts[1]}/", parts[1]))
    if not candidates:
        if fmt == "ipa":
            raise ValueError("IPA is missing Payload/<App>.app/Info.plist")
        raise ValueError("archive is missing <App>.app/Info.plist")
    candidates.sort(key=lambda c: (c[0].count("/"), c[0]))
    return candidates[0]


def _classify(macho, dt_platform_name, host_os, host_arch):
    platforms = macho["platforms"]
    arches = macho["architectures"]
    has_sim = "simulator" in platforms
    has_dev = "device" in platforms
    has_arm64 = any(a in ("arm64", "arm64e") for a in arches)

    if has_sim and not has_dev:
        target = "simulator"
    elif has_dev and not has_sim:
        target = "device"
    elif has_sim and has_dev:
        target = "simulator"
    elif platforms:
        target = platforms[0]
    elif (dt_platform_name or "").lower() == "iphonesimulator":
        target = "simulator"
    elif (dt_platform_name or "").lower() == "iphoneos":
        target = "device"
    else:
        target = "unknown"

    if macho["encrypted"]:
        backend = "unsupported"
        reason = (
            "FairPlay-encrypted App Store binary (LC_ENCRYPTION_INFO cryptid != 0); "
            "use an unencrypted simulator build (.app/.app.zip) or development/ad-hoc arm64 .ipa."
        )
    elif has_sim:
        backend = "coresim"
        if host_arch == "arm64" and not has_arm64 and "x86_64" in arches:
            reason = "iOS Simulator build (x86_64 only; runs on CoreSimulator via Rosetta on Apple Silicon)."
        else:
            reason = "iOS Simulator build; runs headless on CoreSimulator (diet mode)."
    elif has_dev:
        if has_arm64:
            backend = "uikitmac"
            reason = "Unencrypted arm64 iOS device build; runs single-process on Apple Silicon macOS (UIKitForMac)."
        else:
            backend = "unsupported"
            reason = (
                f"iOS device build lacks an arm64 slice (found: {', '.join(arches) or 'none'}); "
                "UIKitForMac requires an unencrypted arm64 binary."
            )
    else:
        backend = "unsupported"
        reason = f"Unsupported Mach-O platform ({', '.join(platforms) or 'unknown'}); expected iOS simulator or arm64 iOS device."

    host_supported = False
    host_note = None
    if backend == "unsupported":
        host_supported = False
        host_note = reason
    elif host_os != "darwin":
        host_supported = False
        host_note = (
            "iOS apps run on macOS (CoreSimulator for simulator builds, Apple Silicon macOS for arm64 .ipa). "
            + ("On arm64 Linux an experimental runner takes unencrypted arm64 device and simulator builds (ipasim/README.md). " if has_arm64 else "")
            + "Use `apksim serve` on Linux with `apksim beam` on a Mac to stream this app."
        )
    elif backend == "uikitmac" and host_arch not in ("arm64", "aarch64"):
        host_supported = False
        host_note = "UIKitForMac (.ipa single-process runner) requires Apple Silicon (arm64) macOS; use a simulator .app/.app.zip build on Intel Macs."
    else:
        host_supported = True

    return target, backend, reason, host_supported, host_note


def inspect_archive(path, host_os=None, host_arch=None):
    """Inspect an .ipa, .app directory, or .app.zip and return a structured dict."""
    p = Path(path)
    if not p.exists():
        raise FileNotFoundError(f"no such iOS bundle: {path}")

    if host_os is None:
        host_os = sys.platform
    if host_arch is None:
        m = os.uname().machine.lower()
        host_arch = "arm64" if m in ("arm64", "aarch64") else ("x86_64" if m in ("x86_64", "amd64") else m)

    low = p.name.lower()
    if p.is_dir():
        if not low.endswith(".app"):
            raise ValueError(f"directory is not an .app bundle: {path}")
        fmt = "app"
        bundle_name = p.name
        real_root = os.path.realpath(str(p))
        plist_path = os.path.realpath(os.path.join(real_root, "Info.plist"))
        if not plist_path.startswith(real_root + os.sep) or not os.path.isfile(plist_path):
            raise ValueError(f"{bundle_name} is missing Info.plist")
        with open(plist_path, "rb") as f:
            plist_data = _read_bounded(f, MAX_PLIST_BYTES, "Info.plist")
        plist = _load_plist(plist_data)
        exe_name = _require_executable(plist)
        exe_path = os.path.realpath(os.path.join(real_root, exe_name))
        if not exe_path.startswith(real_root + os.sep) or not os.path.isfile(exe_path):
            raise ValueError(f"{bundle_name} is missing main executable {exe_name!r}")
        with open(exe_path, "rb") as f:
            macho_bytes = _read_bounded(f, MAX_EXECUTABLE_BYTES, exe_name)
    else:
        if low.endswith(".ipa"):
            fmt = "ipa"
        elif low.endswith(".app.zip") or low.endswith(".zip"):
            fmt = "app.zip"
        else:
            raise ValueError(f"unsupported iOS archive extension: {p.name}")
        with _open_zip(p) as zf:
            validate_zip_entries(zf)
            app_prefix, bundle_name = _find_app_root_in_zip(zf, fmt)
            plist_data = _read_zip_member(zf, app_prefix + "Info.plist", MAX_PLIST_BYTES)
            plist = _load_plist(plist_data)
            exe_name = _require_executable(plist)
            exe_member = app_prefix + exe_name
            if exe_member not in zf.namelist():
                raise ValueError(f"{bundle_name} is missing main executable {exe_name!r}")
            macho_bytes = _read_zip_member(zf, exe_member, MAX_EXECUTABLE_BYTES)

    bundle_id = plist.get("CFBundleIdentifier")
    if not isinstance(bundle_id, str) or not bundle_id.strip():
        raise ValueError("Info.plist is missing CFBundleIdentifier")
    display_name = (
        _plist_string(plist, "CFBundleDisplayName")
        or _plist_string(plist, "CFBundleName")
        or bundle_name.removesuffix(".app")
    )
    version = plist.get("CFBundleShortVersionString")
    build_version = plist.get("CFBundleVersion")
    dt_platform = _plist_string(plist, "DTPlatformName")
    min_os = plist.get("MinimumOSVersion")
    device_families = _device_families(plist.get("UIDeviceFamily"))

    macho = parse_macho(macho_bytes, dt_platform_name=dt_platform)
    if not min_os:
        for s in macho["slices"]:
            if s["minOs"]:
                min_os = s["minOs"]
                break

    target, backend, reason, host_supported, host_note = _classify(macho, dt_platform, host_os, host_arch)

    return {
        "platform": "ios",
        "format": fmt,
        "bundleName": bundle_name,
        "bundleId": str(bundle_id),
        "displayName": display_name,
        "version": str(version) if version is not None else None,
        "buildVersion": str(build_version) if build_version is not None else None,
        "executable": exe_name,
        "minOsVersion": str(min_os) if min_os is not None else None,
        "dtPlatformName": dt_platform,
        "deviceFamilies": device_families,
        "architectures": macho["architectures"],
        "machoPlatforms": macho["platforms"],
        "isFat": macho["isFat"],
        "slices": macho["slices"],
        "iosTarget": target,
        "encrypted": macho["encrypted"],
        "recommendedBackend": backend,
        "supported": backend != "unsupported",
        "reason": reason,
        "hostOS": host_os,
        "hostArch": host_arch,
        "hostSupported": host_supported,
        "hostNote": host_note,
    }


def _load_plist(data):
    try:
        obj = plistlib.loads(data)
    except Exception as exc:
        raise ValueError(f"invalid Info.plist: {exc}") from exc
    if not isinstance(obj, dict):
        raise ValueError("Info.plist root must be a dictionary")
    return obj


def _plist_string(plist, key):
    value = plist.get(key)
    return value if isinstance(value, str) else None


def _device_families(raw):
    """UIDeviceFamily as ints: a list of numbers or numeric strings, or one bare number (as IosArchive.java reads it)."""
    families = []
    for item in raw if isinstance(raw, list) else [raw]:
        if isinstance(item, int) and not isinstance(item, bool):
            families.append(item)
        elif isinstance(raw, list) and isinstance(item, str) and item.strip().isdecimal():
            families.append(int(item))
    return families


def _require_executable(plist):
    exe = plist.get("CFBundleExecutable")
    if not isinstance(exe, str) or not exe.strip() or "/" in exe or "\\" in exe or exe in (".", ".."):
        raise ValueError(f"invalid or missing CFBundleExecutable: {exe!r}")
    return exe


def main(argv=None):
    p = argparse.ArgumentParser(description="Inspect an iOS .ipa, .app, or .app.zip bundle.")
    p.add_argument("--json", action="store_true", help="emit JSON inspection output")
    p.add_argument("--backend", action="store_true", help="print recommended backend (coresim|uikitmac|unsupported)")
    p.add_argument("bundle", help="path to .ipa, .app, or .app.zip")
    args = p.parse_args(argv)
    try:
        info = inspect_archive(args.bundle)
    except (OSError, ValueError, zipfile.BadZipFile, struct.error) as exc:
        print(f"ios_archive: {exc}", file=sys.stderr)
        return 2
    if args.backend:
        print(info["recommendedBackend"])
        if not info["supported"]:
            print(f"[apksim] {info['reason']}", file=sys.stderr)
            return 1
        return 0
    if args.json:
        print(json.dumps(info, sort_keys=True))
    else:
        ver = info["version"] or "?"
        arches = ", ".join(info["architectures"]) or "none"
        print(
            f"{info['bundleId']} ({info['displayName']})  v{ver}  min iOS {info['minOsVersion'] or '?'}  "
            f"target={info['iosTarget']}  arch={arches}  encrypted={info['encrypted']}  "
            f"backend={info['recommendedBackend']}"
        )
        print(f"  {info['reason']}")
        if info["hostNote"] and info["hostNote"] != info["reason"]:
            print(f"  host: {info['hostNote']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
