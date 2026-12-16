"""Local BarFold candidate receipts. Never rebuild or replace a signed candidate."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile
import zipfile


def require(ok, message):
    if not ok:
        raise SystemExit("❌ " + message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def fingerprint(entries):
    return digest(json.dumps(entries, sort_keys=True).encode())


def inputs():
    paths = [Path(n) for n in ("version.txt", "Package.swift", "Package.resolved",
                                "scripts/build.sh", "scripts/lib/signing.sh", "scripts/lib/app-config.sh")]
    for root in ("Sources", "Resources"):
        paths.extend(Path(root).rglob("*"))
    return fingerprint({str(p): digest(p.read_bytes()) for p in paths if p.is_file()})


def contents(app):
    result = {}
    for p in [app, *app.rglob("*")]:
        mode = p.lstat().st_mode
        if stat.S_ISLNK(mode):
            link = os.readlink(p)
            require(not os.path.isabs(link) and app.resolve() in p.resolve().parents,
                    f"Link outside bundle: {p}")
            data = os.fsencode(link)
        elif stat.S_ISDIR(mode):
            data = b""
        else:
            require(stat.S_ISREG(mode), f"Unexpected file in bundle: {p}")
            data = p.read_bytes()
        result[str(p.relative_to(app.parent))] = (mode, digest(data))
    return result


def verify_zip(path, expected):
    seen = set()
    with zipfile.ZipFile(path) as archive:
        for info in archive.infolist():
            name = info.filename.removesuffix("/")
            require(name not in seen and name in expected, f"Unexpected ZIP entry: {name}")
            seen.add(name)
            require((info.external_attr >> 16, digest(archive.read(info))) == expected[name],
                    f"ZIP differs from verified candidate: {name}")
    require(seen == expected.keys(), "ZIP is missing files from the verified candidate")


def checksum(path, archive):
    fields = path.read_text().split()
    require(len(fields) == 2 and fields[0] == digest(archive.read_bytes())
            and fields[1] in (archive.name, f"release/{archive.parent.name}/{archive.name}"),
            f"Checksum mismatch: {path}")


def publish(source, target):
    # An atomic, exclusive link cannot overwrite a concurrent writer's output.
    require(not source.is_symlink() and source.is_file(), f"Invalid staged file: {source}")
    os.link(source, target)


class Candidate:
    def __init__(self, mode, config):
        self.version = Path("version.txt").read_text().strip()
        require(re.fullmatch(r"\d+\.\d+\.\d+", self.version), "Invalid version.txt")
        self.mode, self.config = mode, config
        self.out = Path("release") / self.version
        self.app = self.out / "BarFold.app"
        self.cli = self.out / "barfold"
        self.target = "BarFold.app/Contents/Helpers/barfold"
        self.zip = self.out / f"BarFold-{self.version}.zip"
        self.sidecar = self.out / (self.zip.name + ".sha256")
        self.feed = self.out / "appcast.xml"
        self.notes = self.out / f"BarFold-{self.version}.md"
        require(not self.out.parent.is_symlink() and not self.out.is_symlink(), "Linked release directory")
        self.out.mkdir(parents=True, exist_ok=True)
        self.lock = os.open(self.out / ".barfold.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        fcntl.flock(self.lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for path in (self.zip, self.sidecar, self.feed, self.notes):
            require(not path.is_symlink() and (not path.exists() or path.is_file()), f"Unsafe output: {path}")
        require(not self.app.is_symlink() and (not self.app.exists() or self.app.is_dir()), "Unsafe app path")
        require(not os.path.lexists(self.cli) or (self.cli.is_symlink() and os.readlink(self.cli) == self.target),
                f"Conflicting CLI path: {self.cli}")
        require(not self.sidecar.exists() or self.zip.exists(), "Checksum without ZIP; preserved")
        require(not self.feed.exists() or (self.zip.exists() and self.sidecar.exists() and mode == "local"),
                "Existing appcast conflicts with requested build")
        require(not self.zip.exists() or self.app.exists(), "Existing ZIP has no matching candidate; preserved")

    def receipt(self, entries):
        return self.out / (".build-" + fingerprint(entries) + ".json")

    def metadata(self):
        return {"version": self.version, "mode": self.mode, "configuration": self.config, "sources": inputs()}

    def plan(self):
        if self.app.exists():
            path = self.receipt(contents(self.app))
            require(not path.is_symlink() and path.is_file(), "Unrecognized or changed app; preserving existing output")
            previous = json.loads(path.read_bytes())
            if previous == self.metadata():
                if not self.cli.is_symlink():
                    self.cli.symlink_to(self.target)
                return "reuse"
            require(previous.get("mode") == "adhoc" and not self.zip.exists(),
                    "Signed or archived build differs; use a new version or review the existing candidate")
            subprocess.run(["scripts/signing-check.sh", "--adhoc", str(self.app)],
                           stdout=sys.stderr, check=True)
        return fingerprint(self.metadata())

    def finish(self, staged, requested):
        require(staged.parent.parent == self.out and staged.parent.name.startswith(".build.")
                and staged.name == self.app.name and not staged.is_symlink() and staged.is_dir(),
                "Unexpected staging directory")
        require(self.plan() == requested, "Build inputs changed; staged candidate retained")
        metadata = self.metadata()
        require(fingerprint(metadata) == requested, "Source changed during assembly")
        path = self.receipt(contents(staged))
        if path.exists():
            require(not path.is_symlink() and json.loads(path.read_bytes()) == metadata,
                    "Build receipt already belongs to another configuration")
        else:
            record = staged.parent / "receipt.json"
            with record.open("x") as handle:
                json.dump(metadata, handle, sort_keys=True)
            publish(record, path)
        if self.app.exists():
            # Only a known, verified, unarchived development build may be displaced.
            recovery = staged.parent / "previous-adhoc.app"
            self.app.rename(recovery)
            print(f"Previous development build retained at {recovery}")
        staged.rename(self.app)
        if not self.cli.is_symlink():
            self.cli.symlink_to(self.target)

    def archive(self):
        require(self.plan() == "reuse", "No verified candidate for this configuration")
        flags = ["--adhoc"] if self.mode == "adhoc" else []
        subprocess.run(["scripts/signing-check.sh", *flags, str(self.app)], check=True)
        entries = contents(self.app)
        stage = Path(tempfile.mkdtemp(prefix=".archive.", dir=self.out))
        if self.zip.exists():
            verify_zip(self.zip, entries)
        else:
            staged = stage / self.zip.name
            subprocess.run(["ditto", "-c", "-k", "--norsrc", "--keepParent", self.app, staged], check=True)
            verify_zip(staged, entries)
            require(entries == contents(self.app), "App changed during archive")
            publish(staged, self.zip)
        if not self.sidecar.exists():
            staged = stage / self.sidecar.name
            with staged.open("x") as handle:
                print(digest(self.zip.read_bytes()), self.zip, sep="  ", file=handle)
            publish(staged, self.sidecar)
        checksum(self.sidecar, self.zip)
        print(f"Verified ZIP and SHA-256: {self.zip}")


if __name__ == "__main__":
    action, mode, config, *args = sys.argv[1:]
    candidate = Candidate(mode, config)
    if action == "plan":
        print(candidate.plan())
    elif action == "finish":
        candidate.finish(Path(args[0]), args[1])
    elif action == "archive":
        candidate.archive()
    else:
        sys.exit("Unknown candidate action")
