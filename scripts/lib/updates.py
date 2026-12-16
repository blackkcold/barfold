"""Prepare Sparkle updates from verified inputs; publish the signed feed last."""
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
import zipfile

from candidate import Candidate, checksum, contents, publish, require, verify_zip


SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
TOOLS = Path(".build/artifacts/sparkle/Sparkle/bin")
FOOTER = re.compile(br"<!-- sparkle-signatures:\nedSignature: ([A-Za-z0-9+/=]+)\nlength: ([0-9]+)\n-->\n?\Z")


def regular(path):
    require(path.is_file() and not path.is_symlink(), f"Missing or unsafe update file: {path}")
    return path


def tool(name):
    path = regular(TOOLS / name)
    require(not any(p.is_symlink() for p in path.parents) and os.access(path, os.X_OK),
            f"Untrusted Sparkle tool path: {path}")
    return path


def changelog(version):
    text = Path("CHANGELOG.md").read_text()
    headers = list(re.finditer(r"^## v?([0-9]+\.[0-9]+\.[0-9]+)(?=\s|$)", text, re.M))
    require(headers and headers[0][1] == version, "CHANGELOG.md must start with the current version")
    prior = headers[1][1] if len(headers) > 1 else None
    if prior:
        require(tuple(map(int, prior.split("."))) < tuple(map(int, version.split("."))),
                "Version must increase")
    body = text[headers[0].end():headers[1].start() if prior else None].partition("\n")[2].strip()
    return prior, f"# BarFold {version}\n\n{body}\n"


def prefix(repo, version):
    require(re.fullmatch(r"[\w.-]+/[\w.-]+", repo), "Invalid GitHub repository name")
    return f"https://github.com/{repo}/releases/download/v{version}/"


def verify_feed(feed, archive, version, repo, key, *, notes=None, previous=None):
    data = regular(feed).read_bytes()
    footer = FOOTER.search(data)
    require(footer and footer.start() == int(footer[2]) and data.count(b"<!-- sparkle-signatures:") == 1,
            "Missing or invalid Sparkle feed signature footer")
    checks = [dict(key=key, path=str(feed), length=footer.start(), signature=footer[1].decode())]
    root = ET.fromstring(data)
    items = root.findall("channel/item")
    require(root.tag == "rss" and len(items) == 1 and len(root.findall("channel")) == 1,
            "Expected exactly one update")
    item = items[0]
    for field, expected in (("version", version), ("shortVersionString", version),
                            ("minimumSystemVersion", "14.0")):
        fields = item.findall(SPARKLE + field)
        require(len(fields) == 1 and fields[0].text == expected, f"Unexpected Sparkle {field}")

    def enclosure(element, path):
        length = regular(path).stat().st_size
        require(element.get("url") == prefix(repo, version) + path.name
                and length > 0 and element.get("length") == str(length)
                and element.get(SPARKLE + "edSignature"), f"Incorrect signed enclosure: {path.name}")
        checks.append(dict(key=key, path=str(path), length=length, signature=element.get(SPARKLE + "edSignature")))

    full = item.findall("enclosure")
    require(len(full) == 1 and full[0].get(SPARKLE + "deltaFrom") is None, "Missing unique full package")
    enclosure(full[0], archive)
    delta = None
    if notes is not None:
        require(len(item.findall("description")) == 1 and
                (item.findtext("description") or "").strip() == notes.strip(), "Release notes differ from feed")
        deltas = item.findall(SPARKLE + "deltas/enclosure")
        require(len(deltas) <= 1 and len(item.findall(".//enclosure")) == len(deltas) + 1,
                "Unexpected update enclosures")
        if deltas:
            require(previous and deltas[0].get(SPARKLE + "deltaFrom") == previous,
                    "Delta has no matching verified source")
            name = deltas[0].get("url", "").rsplit("/", 1)[-1]
            require(re.fullmatch(r"[\w.-]+\.delta", name), "Unsafe delta name")
            delta = feed.parent / name
            enclosure(deltas[0], delta)
    subprocess.run(["swift", "scripts/lib/verify-eddsa.swift"], input=json.dumps(checks), text=True, check=True)
    return delta


def previous_input(version, repo, expected_key):
    if not version:
        return None
    selected = None
    for folder in (Path("release") / version, Path(".build/release-inputs") / version):
        require(not any(p.is_symlink() for p in [folder, *folder.parents]), f"Linked previous input: {folder}")
        archive = folder / f"BarFold-{version}.zip"
        sidecar = archive.with_suffix(".zip.sha256")
        feed = folder / "appcast.xml"
        if not any(os.path.lexists(p) for p in (archive, sidecar, feed)):
            continue
        checksum(regular(sidecar), regular(archive))
        with zipfile.ZipFile(archive) as z:
            info = plistlib.loads(z.read("BarFold.app/Contents/Info.plist"))
        key = info.get("SUPublicEDKey")
        require(key and (not expected_key or key == expected_key)
                and info.get("CFBundleIdentifier") == "com.haoran.BarFold"
                and info.get("CFBundleVersion") == version and info.get("CFBundleShortVersionString") == version
                and info.get("SUFeedURL") == f"https://github.com/{repo}/releases/latest/download/appcast.xml",
                "Previous update identity or version mismatch")
        verify_feed(feed, archive, version, repo, key)
        require(not selected or selected.read_bytes() == archive.read_bytes(), "Conflicting previous ZIPs")
        selected = archive
    return selected


def verify_delta(previous, delta, app, stage):
    old = stage / "old"
    restored = stage / "restored" / "BarFold.app"
    restored.parent.mkdir()
    old.mkdir()
    subprocess.run(["ditto", "-x", "-k", previous, old], check=True)
    subprocess.run([tool("BinaryDelta"), "apply", old / "BarFold.app", restored, delta], check=True)
    require(contents(restored) == contents(app), "Delta did not restore the verified app")
    subprocess.run(["scripts/signing-check.sh", restored], check=True)


def release(repo, signing_dir):
    candidate = Candidate("local", "release")
    version = candidate.version
    prior, default_notes = changelog(version)
    candidate.archive()
    info = plistlib.loads((candidate.app / "Contents/Info.plist").read_bytes())
    key = info["SUPublicEDKey"]
    require(info["SUFeedURL"] == f"https://github.com/{repo}/releases/latest/download/appcast.xml",
            "Release feed does not match the target repository")
    old = previous_input(prior, repo, key)
    notes = candidate.notes.read_text() if candidate.notes.exists() else default_notes
    require(notes.startswith(f"# BarFold {version}\n") and notes.partition("\n")[2].strip(),
            "Incorrect or empty release notes")
    stage = Path(tempfile.mkdtemp(prefix=".appcast.", dir=candidate.out))
    feed = candidate.feed
    if not feed.exists():
        feed = stage / "appcast.xml"
        shutil.copyfile(candidate.zip, stage / candidate.zip.name)
        if old:
            shutil.copyfile(old, stage / old.name)
        (stage / candidate.notes.name).write_text(notes)
        seed = regular(signing_dir / "Sparkle.edseed")
        require(seed.stat().st_size > 0 and not seed.stat().st_mode & 0o077, "Invalid EdDSA seed permissions")
        with seed.open("rb") as secret:
            subprocess.run([tool("generate_appcast"), "--ed-key-file", "-",
                            "--download-url-prefix", prefix(repo, version), "--maximum-versions", "1",
                            "--maximum-deltas", "1", "--embed-release-notes", stage], stdin=secret, check=True)
    delta = verify_feed(feed, candidate.zip, version, repo, key, notes=notes, previous=prior if old else None)
    require(not any(p.name != (delta.name if delta else None) for p in candidate.out.glob("*.delta")),
            "Unreferenced existing delta; preserved")
    if delta:
        verify_delta(old, delta, candidate.app, stage)
        target = candidate.out / delta.name
        if os.path.lexists(target):
            require(regular(target).read_bytes() == delta.read_bytes(), "Existing delta differs; preserved")
        else:
            publish(delta, target)
        print(f"差分：{prior} → {version}，已还原并核对 {target}")
    else:
        reason = "Sparkle 未提供适用的差分" if old else "没有可用的上一版输入"
        print(f"完整包（{reason}）")
    require(candidate.plan() == "reuse", "Build changed during feed verification")
    verify_zip(candidate.zip, contents(candidate.app))
    checksum(candidate.sidecar, candidate.zip)
    if not candidate.notes.exists():
        staged_notes = stage / "verified-notes.md"
        staged_notes.write_text(notes)
        publish(staged_notes, candidate.notes)
    require(regular(candidate.notes).read_text() == notes, "Notes changed during release")
    if feed != candidate.feed:
        publish(feed, candidate.feed)
    print(f"Verified: {candidate.zip}, {candidate.sidecar}, {candidate.notes}, {candidate.feed}")


if __name__ == "__main__":
    action, repo, value = sys.argv[1:]
    if action == "prepare":
        prior, _ = changelog(Path("version.txt").read_text().strip())
        old = previous_input(prior, repo, value)
        print(f"Verified previous release: {old}" if old else "完整包：无上一版输入；不生成差分")
    elif action == "release":
        release(repo, Path(value))
    else:
        sys.exit("Unknown update action")
