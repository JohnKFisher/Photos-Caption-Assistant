#!/usr/bin/python3
"""Build a universal Public app from the exact committed source snapshot."""

from __future__ import annotations

import hashlib
import io
import json
import os
import pathlib
import platform
import plistlib
import posixpath
import re
import subprocess
import sys
import tarfile
import tempfile


ROOT = pathlib.Path(__file__).resolve().parent.parent
DISPLAY_NAME = "Photos Caption Assistant"
BUNDLE_ID = "com.jkfisher.PhotosCaptionAssistant"
APP_EXECUTABLE = "PhotosCaptionAssistant"
ATTESTATION_RELATIVE = pathlib.Path("Contents/Resources/SidelarkBuildEvidence.json")
MINIMUM_PUBLIC_BUILD = 28


def run(args: list[str], *, cwd: pathlib.Path = ROOT, capture: bool = False, env: dict[str, str] | None = None) -> str:
    result = subprocess.run(
        args,
        cwd=cwd,
        env=env,
        check=True,
        text=True,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture else None,
    )
    return result.stdout.strip() if capture else ""


def fail(message: str) -> None:
    raise SystemExit(message)


def capture_source(*, require_clean: bool = True) -> tuple[dict[str, object], bytes]:
    status = run(["/usr/bin/git", "status", "--porcelain=v1", "--untracked-files=all"], capture=True)
    if require_clean and status:
        fail("The Public build requires a clean, committed source tree.")
    commit = run(["/usr/bin/git", "rev-parse", "HEAD"], capture=True)
    tree = run(["/usr/bin/git", "rev-parse", f"{commit}^{{tree}}"], capture=True)
    archive = subprocess.run(
        ["/usr/bin/git", "archive", "--format=tar", commit],
        cwd=ROOT,
        check=True,
        stdout=subprocess.PIPE,
    ).stdout
    return ({
        "commit": commit,
        "tree": tree,
        "archive_sha256": hashlib.sha256(archive).hexdigest(),
        "dirty": bool(status),
    }, archive)


def extract_source_archive(archive_bytes: bytes, destination: pathlib.Path) -> None:
    """Extract only regular files, directories, and contained relative symlinks."""
    destination.mkdir(mode=0o700)
    root = destination.resolve(strict=True)
    with tarfile.open(fileobj=io.BytesIO(archive_bytes), mode="r:") as archive:
        for member in archive:
            relative = pathlib.PurePosixPath(member.name)
            if relative.is_absolute() or not relative.parts or any(part in ("", ".", "..") for part in relative.parts):
                fail(f"Committed source archive has an unsafe path: {member.name!r}")
            target = root.joinpath(*relative.parts)
            if member.isdir():
                target.mkdir(parents=True, exist_ok=True, mode=0o700)
                continue
            target.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
            if member.isfile():
                source = archive.extractfile(member)
                if source is None:
                    fail(f"Could not read committed source file: {member.name}")
                with source, target.open("xb") as output:
                    output.write(source.read())
                target.chmod(member.mode & 0o777)
                continue
            if member.issym():
                if member.linkname.startswith("/"):
                    fail(f"Committed source archive has an absolute symlink: {member.name}")
                resolved = posixpath.normpath(posixpath.join(str(relative.parent), member.linkname))
                if resolved == ".." or resolved.startswith("../"):
                    fail(f"Committed source archive has an escaping symlink: {member.name}")
                target.symlink_to(member.linkname)
                continue
            fail(f"Committed source archive contains an unsupported file type: {member.name}")


def write_private_json(path: pathlib.Path, value: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    temporary = path.with_name(f".{path.name}.tmp")
    temporary.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")
    temporary.chmod(0o600)
    temporary.replace(path)


def mark_failure(record: dict[str, object], path: pathlib.Path, phase: str, message: str) -> None:
    record.update({"status": "failed", "failure_phase": phase, "failure": message})
    write_private_json(path, record)


def render_manifest(template_path: pathlib.Path, version: str, build: str, attestation_hash: str) -> dict[str, object]:
    value = json.loads(template_path.read_text(encoding="utf-8"))
    replacements = {
        "__MARKETING_VERSION__": version,
        "__BUILD_NUMBER__": str(build),
        "__ATTESTATION_SHA256__": attestation_hash,
    }

    def replace(item: object) -> object:
        if isinstance(item, str):
            return replacements.get(item, item)
        if isinstance(item, list):
            return [replace(element) for element in item]
        if isinstance(item, dict):
            return {key: replace(element) for key, element in item.items()}
        return item

    manifest = replace(value)
    return manifest


def main() -> None:
    if len(sys.argv) > 1:
        if sys.argv[1] in ("-h", "--help") and len(sys.argv) == 2:
            print("Build a universal Public app from clean committed main into ~/Development/Validation.")
            print("Usage: /usr/bin/python3 scripts/build_public.py")
            return
        fail("This fixed-purpose Public builder accepts no arguments. Use --help for usage.")
    if sys.platform != "darwin":
        fail("The Public macOS build must run on Cernan macOS.")
    if run(["/usr/bin/git", "branch", "--show-current"], capture=True) != "main":
        fail("The Public build must run from main.")

    source_before, archive_bytes = capture_source()
    validation_root = pathlib.Path.home() / "Development" / "Validation"
    if not validation_root.is_dir() or not os.access(validation_root, os.W_OK | os.X_OK):
        fail(f"The established validation output root is missing or unavailable: {validation_root}")

    with tempfile.TemporaryDirectory(prefix="PhotosCaptionAssistant-source-", dir=validation_root) as temporary_name:
        snapshot = pathlib.Path(temporary_name)
        snapshot_source = snapshot / "Source"
        extract_source_archive(archive_bytes, snapshot_source)

        version = (snapshot_source / "VERSION").read_text(encoding="utf-8").strip()
        raw_build = (snapshot_source / "BUILD_NUMBER").read_text(encoding="utf-8").strip()
        if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or not re.fullmatch(r"(?:0|[1-9][0-9]*)", raw_build):
            fail("Committed VERSION must be MAJOR.MINOR.PATCH and BUILD_NUMBER a nonnegative integer.")
        build = int(raw_build)
        if build < MINIMUM_PUBLIC_BUILD:
            fail(f"BUILD_NUMBER {build} is below the reconciled Public build floor {MINIMUM_PUBLIC_BUILD}.")

        info_path = snapshot_source / "Sources/PhotosCaptionAssistant/Resources/Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        if info.get("CFBundleIdentifier") != BUNDLE_ID or info.get("CFBundleDisplayName") != DISPLAY_NAME:
            fail("Committed application identity differs from the approved Public registration.")
        entitlements_path = snapshot_source / "Sources/PhotosCaptionAssistant/Resources/PhotosCaptionAssistant.entitlements"
        entitlements = plistlib.loads(entitlements_path.read_bytes())
        expected_entitlements = {
            "com.apple.security.automation.apple-events": True,
            "com.apple.security.personal-information.photos-library": True,
        }
        if entitlements != expected_entitlements:
            fail("Committed Photos Caption Assistant entitlements differ from the existing approved values.")

        output_root = validation_root / f"PhotosCaptionAssistant-Public-v{version}-build{build}"
        if output_root.exists() or output_root.is_symlink():
            fail(f"Refusing to reuse existing candidate folder: {output_root}. Allocate a higher build number.")
        output_root.mkdir(mode=0o700)
        for name in ("Unsigned", "Signed", "Final", "Packaging", "Manifests", "Evidence", "Publication"):
            (output_root / name).mkdir(mode=0o700)

        record: dict[str, object] = {
            "schema_version": 1,
            "status": "reserved",
            "category": "Public",
            "project": DISPLAY_NAME,
            "bundle_identifier": BUNDLE_ID,
            "marketing_version": version,
            "build_number": build,
            "source_before_build": source_before,
        }
        record_path = output_root / "Evidence/build-record.json"
        write_private_json(record_path, record)

        try:
            record.update({
                "xcode_version": run(["/usr/bin/xcodebuild", "-version"], capture=True),
                "swift_version": run(["/usr/bin/swift", "--version"], capture=True),
                "macos_version": platform.mac_ver()[0],
                "sdk_version": run(["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-version"], capture=True),
                "status": "building",
            })
            write_private_json(record_path, record)
        except subprocess.CalledProcessError as error:
            mark_failure(record, record_path, "toolchain-probe", f"Toolchain probe exited {error.returncode}.")
            fail(f"Public build toolchain probe failed with exit code {error.returncode}; build {build} remains consumed.")

        unsigned_app = output_root / "Unsigned" / f"{DISPLAY_NAME}.app"
        environment = os.environ.copy()
        environment.pop("MACOS_CODESIGN_IDENTITY", None)
        environment.update({"BUILD_CATEGORY": "Public", "SKIP_CODESIGN": "1"})
        build_script = snapshot_source / "scripts/build_app.sh"
        print(f"Building {DISPLAY_NAME} Public {version} ({build}), universal, unsigned for centralized signing.", flush=True)
        result = subprocess.run(["/bin/bash", str(build_script), str(unsigned_app)], cwd=snapshot_source, env=environment, check=False)
        if result.returncode != 0:
            mark_failure(record, record_path, "swiftpm-universal-build", f"build_app.sh exited {result.returncode}.")
            fail(f"Public build failed with exit code {result.returncode}; build {build} remains consumed.")

        try:
            unsigned_info_path = unsigned_app / "Contents/Info.plist"
            built_info = plistlib.loads(unsigned_info_path.read_bytes())
            for key, expected in (
                ("CFBundleDisplayName", DISPLAY_NAME),
                ("CFBundleIdentifier", BUNDLE_ID),
                ("CFBundleShortVersionString", version),
                ("CFBundleVersion", raw_build),
            ):
                if built_info.get(key) != expected:
                    fail(f"Built Info.plist {key} was {built_info.get(key)!r}; expected {expected!r}.")

            executable = built_info.get("CFBundleExecutable")
            if executable != APP_EXECUTABLE:
                fail(f"Unexpected executable name: {executable!r}.")
            binary = unsigned_app / "Contents/MacOS" / executable
            architectures = sorted(run(["/usr/bin/lipo", "-archs", str(binary)], capture=True).split())
            if architectures != ["arm64", "x86_64"]:
                fail(f"Expected arm64 and x86_64; found {architectures}.")

            resource_bundles = sorted(str(path.relative_to(unsigned_app)) for path in (unsigned_app / "Contents/Resources").rglob("*.bundle"))
            if resource_bundles:
                fail(f"Unexpected nested resource bundles may violate Homegrown Apps delivery policy: {resource_bundles}.")
            nested_code = sorted(
                str(path.relative_to(unsigned_app))
                for extension in ("*.framework", "*.xpc", "*.appex")
                for path in unsigned_app.rglob(extension)
            )
            if nested_code:
                fail(f"Unexpected nested code is outside the approved Homegrown Apps metadata exception: {nested_code}.")

            attestation = {
                "schema_version": 1,
                "category": "Public",
                "bundle_identifier": BUNDLE_ID,
                "marketing_version": version,
                "build_number": raw_build,
                "development_features_enabled": False,
            }
            attestation_bytes = (json.dumps(attestation, indent=2) + "\n").encode("utf-8")
            attestation_path = unsigned_app / ATTESTATION_RELATIVE
            attestation_path.parent.mkdir(parents=True, exist_ok=True)
            attestation_path.write_bytes(attestation_bytes)
            attestation_path.chmod(0o644)
            attestation_hash = hashlib.sha256(attestation_bytes).hexdigest()

            shutil_source = snapshot_source / "distribution"
            manifests = output_root / "Manifests"
            (manifests / "PhotosCaptionAssistant.entitlements").write_bytes(entitlements_path.read_bytes())
            (manifests / "PhotosCaptionAssistant.entitlements").chmod(0o600)
            app_manifest = render_manifest(
                shutil_source / "public-app-verification.template.json", version, raw_build, attestation_hash
            )
            dmg_manifest = render_manifest(
                shutil_source / "public-dmg-verification.template.json", version, raw_build, attestation_hash
            )
            signing_plan = json.loads((shutil_source / "macos-signing-plan.json").read_text(encoding="utf-8"))
            write_private_json(manifests / "Public-App.json", app_manifest)
            write_private_json(manifests / "Public-DMG.json", dmg_manifest)
            write_private_json(manifests / "macos-signing-plan.json", signing_plan)

            source_after, _ = capture_source(require_clean=False)
            if source_before != source_after:
                fail("The repository source changed while the committed snapshot was building.")

            record.update({
                "status": "unsigned_app_ready",
                "architectures": architectures,
                "development_features_enabled": False,
                "swiftpm_resource_bundles": resource_bundles,
                "nested_code": nested_code,
                "unsigned_app": str(unsigned_app),
                "attestation_sha256": attestation_hash,
                "source_after_build": source_after,
            })
            write_private_json(record_path, record)
        except (OSError, plistlib.InvalidFileException, subprocess.CalledProcessError, ValueError, KeyError, TypeError) as error:
            mark_failure(record, record_path, "artifact-check", str(error))
            fail(f"Public build artifact check failed; build {build} remains consumed: {error}")
        except SystemExit as error:
            mark_failure(record, record_path, "artifact-check", str(error))
            raise

        print(f"Unsigned app: {unsigned_app}")
        print(f"Public build evidence: {record_path}")
        print(f"Candidate folder: {output_root}")


if __name__ == "__main__":
    main()
