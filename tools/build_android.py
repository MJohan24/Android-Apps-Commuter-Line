import argparse
import json
import os
import shutil
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


PROJECT = Path(__file__).resolve().parents[1]
FLUTTER_ASSETS = "assets/flutter_assets/"
ANDROID_BUILD_TOOLS = "36.1.0"
PACKAGE = "name='com.example.timetable' versionCode='4013'"


def run(*command, capture=False):
    result = subprocess.run(
        command, cwd=PROJECT, check=True, text=True, stdout=subprocess.PIPE if capture else None
    )
    return result.stdout


def signer_digest(apksigner, apk):
    for line in run(apksigner, "verify", "--print-certs", apk, capture=True).splitlines():
        if line.startswith("Signer #1 certificate SHA-256 digest: "):
            return line.split(": ", 1)[1]
    raise RuntimeError("Could not read the APK signing certificate.")


def build_flutter_bundle(flutter, stage):
    defines = {
        "API_BASE_URL": "https://timetable.denis.my.id/api/v1",
        "ADMIN_API_BASE_URL": "https://admin-dashboard-apps-commuter-line.onrender.com/api/v1",
        "ADMIN_STATION_CODE": "MRI",
    }
    gemini_key = os.environ.get("GEMINI_API_KEY")
    if gemini_key:
        defines["GEMINI_API_KEY"] = gemini_key

    bundle = stage / "flutter_assets"
    defines_file = stage / "dart_defines.json"
    run(flutter, "pub", "get", "--enforce-lockfile")
    try:
        defines_file.write_text(json.dumps(defines), encoding="utf-8")
        run(
            flutter, "build", "bundle", "--no-pub", "--debug",
            "--target-platform=android-arm64", f"--asset-dir={bundle}",
            f"--dart-define-from-file={defines_file}",
        )
    finally:
        defines_file.unlink(missing_ok=True)
    return bundle


def replace_flutter_bundle(base_apk, bundle, unaligned_apk):
    with ZipFile(base_apk) as base, ZipFile(unaligned_apk, "w") as apk:
        for snapshot in ("vm_snapshot_data", "isolate_snapshot_data"):
            if base.read(FLUTTER_ASSETS + snapshot) != (bundle / snapshot).read_bytes():
                raise RuntimeError("The Flutter SDK must match the v4013 APK (Flutter 3.41.2).")
        for model in ("coco.onnx", "tactile.onnx", "manifest.json"):
            base.getinfo(f"assets/yolo_experiment/{model}")

        for entry in base.infolist():
            name = entry.filename
            if name.startswith(FLUTTER_ASSETS):
                continue
            if name.startswith("META-INF/") and name.endswith(
                (".SF", ".RSA", ".DSA", ".EC", "/MANIFEST.MF")
            ):
                continue
            info = ZipInfo(name, entry.date_time)
            info.compress_type = entry.compress_type
            info.external_attr = entry.external_attr
            with base.open(entry) as source, apk.open(info, "w") as target:
                shutil.copyfileobj(source, target)

        for path in sorted(bundle.rglob("*")):
            if path.is_file() and path.name != ".last_build_id":
                name = FLUTTER_ASSETS + path.relative_to(bundle).as_posix()
                apk.write(path, name, compress_type=ZIP_DEFLATED)


def main():
    parser = argparse.ArgumentParser(
        description="Build Timetable v4013 using its locally backed-up Android APK and Flutter 3.41.2.",
        epilog="Set TIMETABLE_DEBUG_KEYSTORE_PASSWORD for unattended signing. "
        "Set GEMINI_API_KEY to include a Gemini key in the local build.",
    )
    parser.add_argument("base_apk", type=Path, help="local v4013 APK with the native YOLO runtime")
    parser.add_argument(
        "-o", "--output", type=Path, default=PROJECT / "build/timetable-v4013.apk",
        help="path for the signed APK",
    )
    args = parser.parse_args()
    base_apk, output = args.base_apk.resolve(), args.output.resolve()
    if not base_apk.is_file() or output.exists():
        parser.error("Provide an existing base APK and a new output path.")

    sdk_home = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    if not sdk_home and os.name == "nt":
        sdk_home = Path(os.environ["LOCALAPPDATA"]) / "Android/Sdk"
    tools = Path(sdk_home or ".") / "build-tools" / ANDROID_BUILD_TOOLS
    suffix = ".exe" if os.name == "nt" else ""
    aapt = tools / f"aapt{suffix}"
    zipalign = tools / f"zipalign{suffix}"
    apksigner = tools / ("apksigner.bat" if os.name == "nt" else "apksigner")
    flutter = shutil.which("flutter")
    keystore = Path(os.environ.get("ANDROID_USER_HOME", Path.home() / ".android")) / "debug.keystore"
    if not flutter or not all(path.is_file() for path in (aapt, zipalign, apksigner, keystore)):
        parser.error("Install Flutter and Android build-tools 36.1.0 and provide the v4013 debug keystore.")
    if PACKAGE not in run(aapt, "dump", "badging", base_apk, capture=True):
        parser.error("The base APK must be com.example.timetable v4013.")
    base_signer = signer_digest(apksigner, base_apk)

    signing_password = []
    if os.environ.get("TIMETABLE_DEBUG_KEYSTORE_PASSWORD"):
        signing_password = ["--ks-pass", "env:TIMETABLE_DEBUG_KEYSTORE_PASSWORD"]

    with TemporaryDirectory(prefix="android-v4013-") as temp:
        stage = Path(temp)
        bundle = build_flutter_bundle(flutter, stage)
        unaligned = stage / "unaligned.apk"
        aligned = stage / "aligned.apk"
        signed = stage / "signed.apk"
        replace_flutter_bundle(base_apk, bundle, unaligned)
        run(zipalign, "-P", "16", "4", unaligned, aligned)
        unaligned.unlink()
        run(
            apksigner, "sign", "--ks", keystore, "--ks-key-alias", "androiddebugkey",
            *signing_password, "--v4-signing-enabled", "false",
            "--out", signed, aligned,
        )
        run(zipalign, "-c", "-P", "16", "4", signed)
        if signer_digest(apksigner, signed) != base_signer:
            raise RuntimeError("The debug signing certificate does not match the base APK.")
        output.parent.mkdir(parents=True, exist_ok=True)
        with TemporaryDirectory(prefix="signed-v4013-", dir=output.parent) as final_stage:
            staged_apk = Path(final_stage) / output.name
            shutil.copyfile(signed, staged_apk)
            if output.exists():
                raise FileExistsError(output)
            staged_apk.rename(output)
    print(f"APK: {output}")


if __name__ == "__main__":
    main()
