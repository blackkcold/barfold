"""Exercise the release entry points with a private toolchain, no real signing or app."""
import base64
import fcntl
import hashlib
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile


ROOT = Path(__file__).resolve().parents[1]
VERSION = "0.5.0"
KEY = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
FAKE = r'''#!/bin/bash
set -eu
tool=${0##*/}
for arg in "$@"; do
    case "$arg" in
        *fixture-password*|*fixture-seed*|*fixture-keychain*|*pass:*) echo argument-leak >> "$TRACE";;
    esac
done
case "$tool" in
security)
    if [ "$1" = -i ]; then
        IFS= read -r line
        set -- "${line%% *}"
    fi
    echo "security:$1" >> "$TRACE"
    case "$1" in
        list-keychains)
            if [ "${4:-}" = -s ]; then
                echo restore >> "$TRACE"
                [ "${FAIL:-}" != restore ] || exit 8
                shift 4
                [ "${FAIL:-}" != ignored-restore ] || exit 0
                printf '    "%s"\n' "$@" > "$HOME/search"
            else
                [ "${FAIL:-}" != capture ] || exit 9
                cat "$HOME/search"
            fi;;
        create-keychain)
            if [ -n "${line:-}" ]; then
                kc=${line%\"}; kc=${kc##*\"}
            else
                kc=${!#}
            fi
            case "$kc" in "$TMPDIR"/*) ;; *) exit 21;; esac
            printf '%s' "$kc" > "$HOME/kc"
            touch "$kc"
            if [ "${FAIL:-}" = absent-search ]; then exit 0; fi
            printf '    "%s"\n' "$kc" >> "$HOME/search";;
        import)
            if [ "${FAIL:-}" = import ]; then echo 'import: returned 1' >&2; exit 0; fi
            if [ "${FAIL:-}" = atomic-import ]; then
                kc=$(cat "$HOME/kc")
                mv "$kc" "$kc.previous"
                touch "$kc"
            fi
            if [ "${FAIL:-}" = other-search ]; then printf '    "/fixture/external"\n' >> "$HOME/search"; fi
            case "${line:-}" in *'"'*/'fixture inputs/BarFold.p12"'*'"fixture-password"'*) echo received >> "$TRACE";; esac;;
        find-identity)
            if [ "${FAIL:-}" = wrong-leaf ]; then echo '  1) 0000000000000000000000000000000000000000 "BarFold Code Signing"'; exit 0; fi
            if [ "${FAIL:-}" = self-signed ] && [[ " $* " == *" -v "* ]]; then exit 0; fi
            echo '  1) B7854CE0A4A5D53A5A1B0D0F0839EA94E8910C41 "BarFold Code Signing"';;
        delete-keychain)
            [ "${FAIL:-}" != dispose ] || exit 6
            [ "$2" = "$(cat "$HOME/kc")" ] || exit 22
            mv "$2" "$2.retained";;
    esac;;
openssl)
    prev=""
    for arg in "$@"; do
        if [ "$prev" = -out ]; then
            case "$arg" in "$HOME"/*) touch "$arg";; *) exit 23;; esac
        fi
        prev="$arg"
    done
    case "$*" in
        "rand -hex 24") echo fixture-keychain;;
        "rand -base64 32") echo fixture-seed;;
        "rand -hex 32") echo fixture-password;;
        pkcs12*) for arg in "$@"; do case "$arg" in file:*|stdin|fd:*) echo private-pass >> "$TRACE";; esac; done;;
    esac;;
swift)
    case "$1" in
        build)
            case "$*" in *--show-bin-path*) echo "$HOME/bin-output";; *) echo build >> "$TRACE";; esac;;
        *eddsa-public-key.swift)
            if [ "$(cat)" = fixture-seed ]; then echo private-seed >> "$TRACE"; fi
            echo AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=;;
        *verify-eddsa.swift)
            if [ "${2:-}" = --check-key ]; then [ "$(cat)" = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA= ]; exit; fi
            echo verify-update >> "$TRACE"
            python3 -c 'import base64, hashlib, json, pathlib, sys
for check in json.load(sys.stdin):
    data = pathlib.Path(check["path"]).read_bytes()[:check["length"]]
    if hashlib.sha512(data).digest() != base64.b64decode(check["signature"]):
        sys.exit(3)' ;;
        *) exit 92;;
    esac;;
codesign)
    case "$1" in
        --force)
            if [ "${FAIL:-}" = absent-search ]; then
                grep -Fq "\"$(cat "$HOME/kc")\"" "$HOME/search" || exit 10
            fi
            echo "sign:${!#}" >> "$TRACE"
            [ "${FAIL:-}" != sign ] || exit 7
            if [[ "${!#}" == */BarFold.app ]]; then echo "$3" > "${!#}/Contents/fixture-signature"; fi;;
        --verify)
            [ "${FAIL:-}" != verify ] || exit 8
            if [[ "$*" == *'certificate leaf = H"b7854ce0a4a5d53a5a1b0d0f0839ea94e8910c41"'* ]]; then
                echo "leaf:${!#}" >> "$TRACE"
                if [ "${FAIL:-}" = leaf ] && [[ "${!#}" == */Updater.app ]]; then exit 11; fi
            fi;;
        -d*)
            echo "inspect:${!#}" >> "$TRACE"
            if [ "${FAIL:-}" = nested ] && [[ "${!#}" == */Installer.xpc ]]; then
                echo 'Authority=Different signer' >&2
                exit 0
            fi
            app=${!#}
            marker="${app%%BarFold.app*}BarFold.app/Contents/fixture-signature"
            if { [ -f "$marker" ] && [ "$(cat "$marker")" = - ]; } ||
               { [ ! -f "$marker" ] && [ "${MODE:-}" = adhoc ]; }; then echo Signature=adhoc >&2
            else echo 'Authority=BarFold Code Signing' >&2; fi;;
        *) exit 98;;
    esac;;
rm) echo blocked-removal >> "$TRACE";;
op) echo blocked-op >> "$TRACE"; exit 93;;
install_name_tool)
    [ "${FAIL:-}" != rpath ] || exit 5
    echo "$2" >> "${!#}";;
otool)
    if grep -q '^@executable_path/../Frameworks$' "${!#}"; then
        printf '          cmd LC_RPATH\n         path @executable_path/../Frameworks (offset 12)\n'
    fi;;
*) exit 99;;
esac
'''


class ReleaseFixture(unittest.TestCase):
    def setUp(self):
        (ROOT / ".build").mkdir(exist_ok=True)
        self.root = Path(tempfile.mkdtemp(prefix="rel-", dir=ROOT / ".build"))
        self.work = self.root / "checkout with spaces"
        self.work.mkdir()
        shutil.copytree(ROOT / "scripts", self.work / "scripts", ignore=shutil.ignore_patterns("__pycache__"))
        (self.work / "version.txt").write_text(VERSION + "\n")
        (self.work / "CHANGELOG.md").write_text("## 0.5.0 — Test\n\n- Offline fixture\n\n## 0.4.0 — Older\n\n- Old notes\n")
        self.out = self.work / "release" / VERSION
        self.app = self.out / "BarFold.app"
        self.zip = self.out / f"BarFold-{VERSION}.zip"
        self.sum = self.out / (self.zip.name + ".sha256")
        self.feed = self.out / "appcast.xml"
        self.trace = self.root / "trace"
        self.trace.touch()
        self.search = self.root / "search"
        self.initial = '    "/fixture/keychain one"\n    "/fixture/keychain two"\n'
        self.search.write_text(self.initial)
        self.bin = self.root / "tools"
        self.bin.mkdir()
        self.secrets = self.root / "fixture inputs"
        self.secrets.mkdir(mode=0o700)
        for name, data in [("BarFold.p12", "placeholder"), ("BarFold.p12.password", "fixture-password"),
                           ("Sparkle.public-key", KEY), ("Sparkle.edseed", "fixture-seed")]:
            (self.secrets / name).write_text(data)
            (self.secrets / name).chmod(0o600)
        for tool in ["security", "openssl", "swift", "codesign", "rm", "op", "install_name_tool", "otool"]:
            self.tool(tool, FAKE)
        scratch = self.root / "scratch"
        scratch.mkdir(mode=0o700)
        self.env = dict(PATH=f"{self.bin}:/usr/bin:/bin", HOME=str(self.root), TMPDIR=str(scratch),
                        TRACE=str(self.trace), BARFOLD_SIGNING_DIR=str(self.secrets))
        self.products = self.root / "bin-output"
        self.products.mkdir()
        self.framework = self.products / "Sparkle.framework/Versions/B"
        for name in ("BarFold", "barfoldctl", "Sparkle.framework/Versions/B/Sparkle",
                     "Sparkle.framework/Versions/B/Autoupdate"):
            p = self.products / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text("fixture software\n")
            p.chmod(0o755)
        for name in ("XPCServices/Downloader.xpc", "XPCServices/Installer.xpc", "Updater.app"):
            (self.framework / name).mkdir(parents=True)

    def tool(self, name, text):
        path = self.bin / name
        path.write_text(text)
        path.chmod(0o755)

    def run_script(self, command, *args, **extra):
        for name in ("security", "codesign", "swift", "openssl", "rm"):
            self.assertEqual(shutil.which(name, path=self.env["PATH"]), str(self.bin / name))
        return subprocess.run(["/bin/bash", "scripts/" + command, *args], cwd=self.work,
                              capture_output=True, text=True, env={**self.env, **extra},
                              stdin=subprocess.DEVNULL, timeout=30)

    def success(self, result):
        self.assertEqual(result.returncode, 0, (result.stdout[-600:], result.stderr[-600:]))

    def events(self):
        return self.trace.read_text().splitlines()

    def candidate(self, **changes):
        contents = self.app / "Contents"
        (contents / "Helpers").mkdir(parents=True)
        (contents / "Resources").mkdir()
        (contents / "MacOS").mkdir()
        shutil.copy2(self.products / "barfoldctl", contents / "Helpers/barfold")
        shutil.copy2(self.products / "BarFold", contents / "MacOS/BarFold")
        with (contents / "MacOS/BarFold").open("a") as app:
            app.write("@executable_path/../Frameworks\n")
        shutil.copytree(self.products / "Sparkle.framework", contents / "Frameworks/Sparkle.framework")
        (contents / "Resources/version.txt").write_text(VERSION + "\n")
        info = dict(CFBundleIdentifier="com.haoran.BarFold", CFBundleExecutable="BarFold",
                    CFBundleShortVersionString=VERSION, CFBundleVersion=VERSION, SUPublicEDKey=KEY,
                    SURequireSignedFeed=True, SUVerifyUpdateBeforeExtraction=True,
                    SUFeedURL="https://github.com/blackkcold/barfold/releases/latest/download/appcast.xml")
        info.update(changes)
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        return contents


class SigningTests(ReleaseFixture):
    def test_unlisted_temporary_keychain_is_visible_only_during_signing(self):
        self.success(self.run_script("build.sh", "--local-signed", FAIL="absent-search"))
        self.assertEqual(self.search.read_text(), self.initial)
        self.assertEqual(sum(x.startswith("sign:") for x in self.events()), 7)
        self.assertIn("security:delete-keychain", self.events())

    def test_pinned_self_signed_identity_does_not_need_system_trust(self):
        self.success(self.run_script("build.sh", "--local-signed", FAIL="self-signed"))
        self.assertEqual(sum(x.startswith("leaf:") for x in self.events()), 7)

    def test_atomic_keychain_import_is_closed_after_signing(self):
        self.success(self.run_script("build.sh", "--local-signed", FAIL="atomic-import"))
        self.assertIn("security:lock-keychain", self.events())
        self.assertIn("security:delete-keychain", self.events())
        self.assertEqual(self.search.read_text(), self.initial)

    def test_wrong_leaf_cannot_start_signing(self):
        result = self.run_script("build.sh", "--local-signed", FAIL="wrong-leaf")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(x.startswith("sign:") for x in self.events()))
        self.assertEqual(self.search.read_text(), self.initial)

    def test_busy_signing_directory_cannot_touch_search_list(self):
        import os
        directory = os.open(self.secrets, os.O_RDONLY)
        try:
            fcntl.flock(directory, fcntl.LOCK_EX | fcntl.LOCK_NB)
            result = self.run_script("build.sh", "--local-signed")
        finally:
            os.close(directory)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(e.startswith("security:") for e in self.events()))
        self.assertFalse(self.app.exists())

    def test_concurrent_search_change_is_not_overwritten(self):
        result = self.run_script("build.sh", "--local-signed", FAIL="other-search")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("/fixture/external", self.search.read_text())
        self.assertNotIn("restore", self.events())
        self.assertNotIn("security:delete-keychain", self.events())
        self.assertFalse(self.app.exists())

    def test_unsafe_password_file_is_rejected_before_keychain_access(self):
        password = self.secrets / "BarFold.p12.password"
        password.chmod(0o644)
        result = self.run_script("build.sh", "--local-signed")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("security:create-keychain", self.events())

    def test_wrong_public_key_blocks_signing_even_without_prior_zip(self):
        (self.secrets / "Sparkle.public-key").write_text("AQ" + KEY[2:])
        result = self.run_script("build.sh", "--local-signed")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("security:create-keychain", self.events())

    def test_credentials_are_not_command_arguments(self):
        result = self.run_script("build.sh", "--local-signed")
        self.success(result)
        self.assertNotIn("argument-leak", self.events())
        self.assertIn("received", self.events())
        self.assertNotIn("fixture-password", result.stdout + result.stderr)
        self.assertEqual(self.search.read_text(), self.initial)
        self.assertIn("security:delete-keychain", self.events())

    def test_capture_failure_stops_before_creation(self):
        result = self.run_script("build.sh", "--local-signed", FAIL="capture")
        self.assertNotIn("security:create-keychain", self.events())
        self.assertNotEqual(result.returncode, 0)

    def test_restore_failure_cannot_pass_or_dispose(self):
        result = self.run_script("build.sh", "--local-signed", FAIL="restore")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("security:delete-keychain", self.events())
        self.assertFalse(self.app.exists())

    def test_restore_requires_readback(self):
        result = self.run_script("build.sh", "--local-signed", FAIL="ignored-restore")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("security:delete-keychain", self.events())

    def test_failed_signature_restores_the_original_list(self):
        result = self.run_script("build.sh", "--local-signed", FAIL="sign")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.search.read_text(), self.initial)
        self.assertIn("security:delete-keychain", self.events())

    def test_interactive_import_error_stops_before_codesign(self):
        result = self.run_script("build.sh", "--local-signed", FAIL="import")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(s.startswith("sign:") for s in self.events()))
        self.assertEqual(self.search.read_text(), self.initial)

    def test_disposal_failure_is_not_success(self):
        result = self.run_script("build.sh", "--local-signed", FAIL="dispose")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.search.read_text(), self.initial)
        self.assertIn("security:lock-keychain", self.events())
        self.assertLess(self.events().index("security:lock-keychain"),
                        self.events().index("security:delete-keychain"))

    def test_setup_passes_secret_inputs_privately(self):
        empty = self.root / "empty"
        result = self.run_script("setup-signing.sh", "apply", BARFOLD_CONFIRM_SIGNING="1",
                                 BARFOLD_SIGNING_DIR=str(empty))
        self.success(result)
        self.assertNotIn("argument-leak", self.events())
        self.assertIn("private-pass", self.events())
        self.assertIn("private-seed", self.events())
        self.assertNotIn("blocked-op", self.events())

    def test_partial_existing_identity_is_not_regenerated(self):
        partial = self.root / "partial"
        partial.mkdir()
        (partial / "Sparkle.edseed").write_text("existing-fixture")
        result = self.run_script("setup-signing.sh", "apply", BARFOLD_CONFIRM_SIGNING="1",
                                 BARFOLD_SIGNING_DIR=str(partial))
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((partial / "Sparkle.edseed").read_text(), "existing-fixture")


class CheckTests(ReleaseFixture):
    def test_unusable_sparkle_load_path_cannot_pass(self):
        result = self.run_script("build.sh", "--local-signed", FAIL="rpath")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("security:create-keychain", self.events())

    def test_check_detects_missing_runtime_path(self):
        contents = self.candidate()
        (contents / "MacOS/BarFold").write_text("no framework path\n")
        self.assertNotEqual(self.run_script("signing-check.sh").returncode, 0)

    def test_conflicting_modes_do_not_start_signed_build(self):
        for script, flags in [("release.sh", ["--adhoc", "--signed"]),
                              ("build.sh", ["--adhoc", "--local-signed"])]:
            with self.subTest(script=script):
                self.assertEqual(self.run_script(script, *flags).returncode, 2)
                self.assertNotIn("build", self.events())

    def test_signed_candidate_and_explicit_path(self):
        self.candidate()
        self.success(self.run_script("signing-check.sh", str(self.app)))
        self.assertEqual(len([s for s in self.events() if s.startswith("inspect:")]), 7)

    def test_development_build_allows_empty_public_key_only_as_adhoc(self):
        self.candidate(SUPublicEDKey="")
        self.success(self.run_script("signing-check.sh", "--adhoc", MODE="adhoc"))
        self.assertNotEqual(self.run_script("signing-check.sh", MODE="adhoc").returncode, 0)
        self.assertNotEqual(self.run_script("signing-check.sh").returncode, 0)

    def test_missing_framework_is_fatal(self):
        contents = self.candidate()
        (contents / "Frameworks").rename(self.root / "not-embedded")
        self.assertNotEqual(self.run_script("signing-check.sh").returncode, 0)

    def test_build_rejects_missing_framework_before_signing(self):
        self.framework.parent.parent.rename(self.root / "unavailable")
        result = self.run_script("build.sh", "--local-signed")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("security:create-keychain", self.events())

    def test_missing_updater_is_fatal(self):
        contents = self.candidate()
        (contents / "Frameworks/Sparkle.framework/Versions/B/Updater.app").rename(self.root / "missing")
        self.assertNotEqual(self.run_script("signing-check.sh").returncode, 0)

    def test_other_nested_signer_is_rejected(self):
        self.candidate()
        self.assertNotEqual(self.run_script("signing-check.sh", FAIL="nested").returncode, 0)

    def test_same_name_different_certificate_is_not_the_fixed_identity(self):
        self.candidate()
        self.assertNotEqual(self.run_script("signing-check.sh", FAIL="leaf").returncode, 0)
        self.assertTrue(any(s.endswith("/Updater.app") for s in self.events() if s.startswith("leaf:")))

    def test_component_version_must_match(self):
        contents = self.candidate()
        (contents / "Resources/version.txt").write_text("0.4.0\n")
        self.assertNotEqual(self.run_script("signing-check.sh").returncode, 0)

    def test_app_identity_and_update_policy(self):
        contents = self.candidate()
        path = contents / "Info.plist"
        good = plistlib.loads(path.read_bytes())
        for key, value in [("CFBundleIdentifier", "other"), ("CFBundleShortVersionString", "0.4.0"),
                           ("CFBundleVersion", "0.4.0"), ("SUPublicEDKey", "invalid"),
                           ("SUPublicEDKey", "AQ" + KEY[2:]), ("SURequireSignedFeed", False),
                           ("SUVerifyUpdateBeforeExtraction", False), ("SUFeedURL", "https://example.org")]:
            with self.subTest(field=key):
                path.write_bytes(plistlib.dumps({**good, key: value}))
                self.assertNotEqual(self.run_script("signing-check.sh").returncode, 0)


class HandoffTests(ReleaseFixture):
    def test_verified_build_is_reused_without_resigning(self):
        self.success(self.run_script("build.sh", "--local-signed"))
        self.success(self.run_script("signing-check.sh"))
        self.success(self.run_script("build.sh", "--local-signed"))
        self.assertEqual(self.events().count("build"), 1)
        self.assertEqual(sum(e.startswith("sign:") for e in self.events()), 7)

    def test_stale_source_blocks_before_issuing_any_more_signatures(self):
        self.success(self.run_script("build.sh", "--local-signed"))
        (self.work / "Sources").mkdir()
        (self.work / "Sources/Changed.swift").write_text("let change = 1\n")
        result = self.run_script("release.sh", "--signed")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.events().count("build"), 1)
        self.assertFalse(self.zip.exists())

    def test_changed_bundle_is_not_archived(self):
        self.success(self.run_script("build.sh", "--adhoc", MODE="adhoc"))
        (self.app / "Contents/Helpers/barfold").write_text("changed after verification\n")
        self.assertNotEqual(self.run_script("release.sh", "--adhoc", MODE="adhoc").returncode, 0)
        self.assertEqual(self.events().count("build"), 1)
        self.assertFalse(self.zip.exists())

    def test_direct_adhoc_and_resume_keep_the_same_zip(self):
        self.success(self.run_script("release.sh", "--adhoc", MODE="adhoc"))
        original = self.zip.stat().st_ino
        self.assertEqual(hashlib.sha256(self.zip.read_bytes()).hexdigest(), self.sum.read_text().split()[0])
        self.assertFalse(self.feed.exists())
        self.success(self.run_script("release.sh", "--adhoc", MODE="adhoc"))
        self.assertEqual(self.zip.stat().st_ino, original)
        self.assertEqual(self.events().count("build"), 1)
        self.assertNotIn("blocked-removal", self.events())

    def test_resume_does_not_trust_self_consistent_but_different_zip(self):
        self.success(self.run_script("release.sh", "--adhoc", MODE="adhoc"))
        with zipfile.ZipFile(self.zip, "a") as bad:
            bad.writestr("BarFold.app/extra-file", b"changed")
        digest = hashlib.sha256(self.zip.read_bytes()).hexdigest()
        self.sum.write_text(digest + "  " + self.zip.name + "\n")
        self.assertNotEqual(self.run_script("release.sh", "--adhoc", MODE="adhoc").returncode, 0)
        self.assertEqual(self.events().count("build"), 1)
        self.assertEqual(hashlib.sha256(self.zip.read_bytes()).hexdigest(), digest)

    def test_unknown_existing_output_is_never_replaced(self):
        self.out.mkdir(parents=True)
        self.zip.write_bytes(b"other build")
        result = self.run_script("release.sh", "--adhoc", MODE="adhoc")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.zip.read_bytes(), b"other build")
        self.assertNotIn("build", self.events())

    def test_symlink_is_rejected_before_build(self):
        self.out.mkdir(parents=True)
        self.sum.symlink_to(self.root / "would-escape")
        result = self.run_script("release.sh", "--adhoc", MODE="adhoc")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("build", self.events())
        self.assertFalse((self.root / "would-escape").exists())

    def test_interrupted_before_checksum_can_resume_matching_archive(self):
        self.success(self.run_script("release.sh", "--adhoc", MODE="adhoc"))
        self.sum.rename(self.root / "prior-checksum")
        self.success(self.run_script("release.sh", "--adhoc", MODE="adhoc"))
        self.assertEqual(self.sum.read_bytes(), (self.root / "prior-checksum").read_bytes())
        self.assertEqual(self.events().count("build"), 1)

    def test_dev_can_be_rebuilt_then_promoted_without_replacing_signed_work(self):
        self.success(self.run_script("build.sh", "--debug", "--adhoc", MODE="adhoc"))
        self.success(self.run_script("build.sh", "--local-signed"))
        self.assertEqual(self.events().count("build"), 2)
        before = self.app.stat().st_ino
        self.assertNotEqual(self.run_script("build.sh", "--debug", "--adhoc", MODE="adhoc").returncode, 0)
        self.assertEqual(self.events().count("build"), 2)
        self.assertEqual(self.app.stat().st_ino, before)

    def test_cli_link_conflict_stops_before_build(self):
        self.out.mkdir(parents=True)
        (self.out / "barfold").write_text("unrelated")
        result = self.run_script("build.sh", "--local-signed")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("build", self.events())
        self.assertEqual((self.out / "barfold").read_text(), "unrelated")


# The generator and verifier communicate via deterministic SHA-512 stand-ins.
# Actual CryptoKit verification is checked separately against public artifacts.
GENERATOR = r'''#!/usr/bin/env python3
import base64, hashlib, os, sys
from pathlib import Path
from xml.sax.saxutils import escape

args = sys.argv[1:]
directory = Path(args[-1])
failure = os.environ.get("FAIL")
with Path(os.environ["TRACE"]).open("a") as log:
    print("generate", file=log)
    if args[args.index("--ed-key-file") + 1] == "-" and sys.stdin.read() == "fixture-seed":
        print("private-input", file=log)
    if (directory / "BarFold-0.4.0.zip").exists():
        print("previous-staged", file=log)
    if any("fixture-seed" in arg for arg in args):
        print("argument-leak", file=log)
prefix = args[args.index("--download-url-prefix") + 1]
archive = directory / "BarFold-0.5.0.zip"
notes = escape(archive.with_suffix(".md").read_text())
def signature(data):
    return base64.b64encode(hashlib.sha512(data).digest()).decode()

version = "0.6.0" if failure == "version" else "0.5.0"
url = prefix + archive.name if failure != "url" else "https://invalid.example/bad.zip"
size = archive.stat().st_size + int(failure == "length")
signed = signature(archive.read_bytes() if failure != "package-signature" else b"other")
delta = ""
if failure in ("delta", "bad-apply", "unseeded", "bad-delta", "wrong-from"):
    patch = directory / "BarFold0.5.0-0.4.0.delta"
    patch.write_bytes(b"fixture-delta")
    source = "0.2.0" if failure == "wrong-from" else "0.4.0"
    sig = signature(b"broken" if failure == "bad-delta" else patch.read_bytes())
    delta = (f'<sparkle:deltas><enclosure url="{prefix}{patch.name}" length="{patch.stat().st_size}" '
             f'sparkle:edSignature="{sig}" sparkle:deltaFrom="{source}"/></sparkle:deltas>')
feed = (f'<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>'
        f'<sparkle:version>{version}</sparkle:version><sparkle:shortVersionString>0.5.0</sparkle:shortVersionString>'
        f'<sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>'
        f'<description sparkle:format="markdown">{notes}</description>'
        f'<enclosure url="{url}" type="application/octet-stream" length="{size}" sparkle:edSignature="{signed}"/>'
        f'{delta}</item></channel></rss>').encode()
sig = signature(feed if failure != "feed-signature" else b"different")
footer = f'<!-- sparkle-signatures:\nedSignature: {sig}\nlength: {len(feed)}\n-->\n'.encode()
(directory / "appcast.xml").write_bytes(feed if failure == "unsigned" else feed + footer)
if failure == "interrupt":
    sys.exit(19)
'''


class UpdateTests(ReleaseFixture):
    def setUp(self):
        super().setUp()
        tools = self.work / ".build/artifacts/sparkle/Sparkle/bin"
        tools.mkdir(parents=True)
        binary_delta = '''#!/bin/bash
set -eu
[ "$1" = apply ] && [ -d "$2" ] && [ -f "$4" ] || exit 21
echo applied >> "$TRACE"
ditto release/0.5.0/BarFold.app "$3"
if [ "${FAIL:-}" = bad-apply ]; then echo damaged >> "$3/Contents/Helpers/barfold"; fi
'''
        for name, script in [("generate_appcast", GENERATOR), ("BinaryDelta", binary_delta)]:
            (tools / name).write_text(script)
            (tools / name).chmod(0o755)
        self.notes = self.zip.with_suffix(".md")
        self.delta = self.out / "BarFold0.5.0-0.4.0.delta"

    def previous(self):
        directory = self.work / "release/0.4.0"
        directory.mkdir(parents=True)
        path = directory / "BarFold-0.4.0.zip"
        metadata = dict(CFBundleIdentifier="com.haoran.BarFold", CFBundleVersion="0.4.0",
                        CFBundleShortVersionString="0.4.0", SUPublicEDKey=KEY,
                        SUFeedURL="https://github.com/blackkcold/barfold/releases/latest/download/appcast.xml")
        with zipfile.ZipFile(path, "x") as z:
            z.writestr("BarFold.app/Contents/Info.plist", plistlib.dumps(metadata))
        data = path.read_bytes()
        (directory / (path.name + ".sha256")).write_text(hashlib.sha256(data).hexdigest() + "  " + path.name)
        sig = base64.b64encode(hashlib.sha512(data).digest()).decode()
        feed = (f'<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>'
                f'<sparkle:version>0.4.0</sparkle:version><sparkle:shortVersionString>0.4.0</sparkle:shortVersionString>'
                f'<sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>'
                f'<enclosure url="https://github.com/blackkcold/barfold/releases/download/v0.4.0/{path.name}" '
                f'length="{len(data)}" type="application/octet-stream" sparkle:edSignature="{sig}"/></item></channel></rss>').encode()
        sig = base64.b64encode(hashlib.sha512(feed).digest()).decode()
        (directory / "appcast.xml").write_bytes(feed + f'<!-- sparkle-signatures:\nedSignature: {sig}\nlength: {len(feed)}\n-->\n'.encode())
        return path

    def test_signed_commands_reuse_bytes_and_report_full_package(self):
        self.success(self.run_script("build.sh", "--local-signed"))
        self.success(self.run_script("signing-check.sh"))
        result = self.run_script("release.sh", "--signed")
        self.success(result)
        self.assertIn("完整包", result.stdout)
        self.assertIn("private-input", self.events())
        self.assertNotIn("argument-leak", self.events())
        self.assertIn("verify-update", self.events())
        self.assertNotIn("Old notes", self.notes.read_text())
        self.assertIn("Offline fixture", ET.parse(self.feed).findtext("channel/item/description"))
        self.assertEqual(self.events().count("build"), 1)
        self.assertEqual(len([e for e in self.events() if e.startswith("sign:")]), 7)
        before = {p: (p.stat().st_ino, p.read_bytes()) for p in (self.feed, self.zip, self.sum, self.notes)}
        (self.secrets / "Sparkle.edseed").rename(self.root / "unused")
        self.success(self.run_script("release.sh", "--signed"))
        self.assertEqual(self.events().count("generate"), 1)
        self.assertEqual(before, {p: (p.stat().st_ino, p.read_bytes()) for p in before})

    def test_failed_generator_never_publishes_partial_feed_and_can_resume(self):
        self.assertNotEqual(self.run_script("release.sh", "--signed", FAIL="interrupt").returncode, 0)
        self.assertFalse(self.feed.exists())
        original = self.zip.stat().st_ino
        self.success(self.run_script("release.sh", "--signed"))
        self.assertEqual(self.zip.stat().st_ino, original)
        self.assertEqual(self.events().count("build"), 1)

    def test_invalid_enclosures_or_feed_never_leave_the_staging_area(self):
        for problem in ("version", "url", "length", "unsigned", "package-signature", "feed-signature", "unseeded"):
            with self.subTest(problem=problem):
                result = self.run_script("release.sh", "--signed", FAIL=problem)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(self.feed.exists())
                self.assertFalse(self.delta.exists())
        self.assertEqual(self.events().count("generate"), 7)

    def test_bad_existing_feed_rejected_without_regeneration(self):
        self.success(self.run_script("release.sh", "--signed"))
        self.feed.write_bytes(self.feed.read_bytes() + b"changed")
        self.assertNotEqual(self.run_script("release.sh", "--signed").returncode, 0)
        self.assertTrue(self.feed.read_bytes().endswith(b"changed"))
        self.assertEqual(self.events().count("generate"), 1)

    def test_corrupt_or_linked_legacy_inputs_block_before_build(self):
        path = self.previous()
        sidecar = path.with_suffix(".zip.sha256")
        saved = self.root / "saved"
        sidecar.rename(saved)
        for case in ("missing", "link", "hash", "signature"):
            if case == "link":
                sidecar.symlink_to(saved)
            if case == "hash":
                sidecar.rename(self.root / "retained-link")
                sidecar.write_text("0" * 64 + "  " + path.name)
            if case == "signature":
                sidecar.write_bytes(saved.read_bytes())
                previous_feed = path.parent / "appcast.xml"
                previous_feed.write_bytes(previous_feed.read_bytes().replace(b"<rss ", b"<rss  "))
            with self.subTest(case=case):
                self.assertNotEqual(self.run_script("release.sh", "--signed").returncode, 0)
                self.assertNotIn("build", self.events())

    def test_only_verified_and_applied_delta_can_enter_release(self):
        path = self.previous()
        before = path.read_bytes()
        for failure in ("bad-delta", "wrong-from", "bad-apply"):
            with self.subTest(failure=failure):
                self.assertNotEqual(self.run_script("release.sh", "--signed", FAIL=failure).returncode, 0)
                self.assertFalse(self.feed.exists())
                self.assertFalse(self.delta.exists())
        self.assertEqual(self.events().count("applied"), 1)
        self.success(self.run_script("release.sh", "--signed", FAIL="delta"))
        self.assertEqual(self.events().count("previous-staged"), 4)
        self.assertEqual(self.events().count("applied"), 2)
        self.assertEqual(path.read_bytes(), before)
        self.assertEqual(self.delta.read_bytes(), b"fixture-delta")
        self.assertTrue(self.feed.is_file())
        self.delta.write_bytes(b"spoiled-delta")
        self.assertNotEqual(self.run_script("release.sh", "--signed").returncode, 0)
        self.assertEqual(self.events().count("generate"), 4)

    def test_wrong_notes_preserved_and_rejected(self):
        self.out.mkdir(parents=True)
        self.notes.write_text("# BarFold 0.4.0\n")
        self.assertNotEqual(self.run_script("release.sh", "--signed").returncode, 0)
        self.assertFalse(self.feed.exists())
        self.assertEqual(self.notes.read_text(), "# BarFold 0.4.0\n")


if __name__ == "__main__":
    unittest.main(verbosity=2)
