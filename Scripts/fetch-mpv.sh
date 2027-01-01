#!/bin/bash
# Fetches the libmpv stack used by the internal MPV engine and trims it to tvOS slices.
#
# These are the same artifacts MPVKit resolves through SPM. They are fetched here instead because
# Xcode's resolver can stall on a GitHub credential prompt, and because ~300 MB of binaries do not
# belong in git.
#
# Run once after cloning, then: xcodegen generate && xcodebuild ...
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR="$ROOT/Vendor"
LOCK="$ROOT/Scripts/mpv-artifacts.lock"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/frameworks"
echo "Fetching and verifying locked xcframeworks …"
while read -r name checksum url; do
  [[ -z "$name" || "$name" == \#* ]] && continue
  # Never silently reuse an unverified pre-existing framework.
  if [ -e "$VENDOR/$name.xcframework" ]; then
    echo "Refusing to overwrite existing $name.xcframework" >&2
    exit 1
  fi
  echo "  ↓ $name"
  curl --fail --silent --show-error --location --retry 3 --retry-delay 2 \
    -o "$TMP/$name.zip" "$url"
  actual="$(shasum -a 256 "$TMP/$name.zip" | cut -d ' ' -f 1)"
  if [ "$actual" != "$checksum" ]; then
    echo "Checksum mismatch for $name" >&2
    exit 1
  fi
  unzip -q "$TMP/$name.zip" -d "$TMP/frameworks"
  [ -d "$TMP/frameworks/$name.xcframework" ] || { echo "Missing $name framework" >&2; exit 1; }
done < "$LOCK"

# Keep only tvOS slices, and rewrite each Info.plist so it matches what is left on disk —
# Xcode refuses an xcframework whose plist lists a slice that is not there.
python3 - "$TMP/frameworks" <<'PY'
import plistlib, shutil, sys, pathlib
vendor = pathlib.Path(sys.argv[1])
for fw in sorted(vendor.glob("*.xcframework")):
    for slice_dir in list(fw.iterdir()):
        if slice_dir.is_dir() and not slice_dir.name.startswith("tvos"):
            shutil.rmtree(slice_dir)
    plist = fw / "Info.plist"
    if not plist.exists():
        continue
    data = plistlib.loads(plist.read_bytes())
    data["AvailableLibraries"] = [
        lib for lib in data.get("AvailableLibraries", [])
        if (fw / lib["LibraryIdentifier"]).exists()
    ]
    plist.write_bytes(plistlib.dumps(data))
    if not data["AvailableLibraries"]:
        raise SystemExit(f"{fw.name} has no tvOS slice")
PY

mkdir -p "$VENDOR"
while read -r name checksum url; do
  [[ -z "$name" || "$name" == \#* ]] && continue
  mv -n "$TMP/frameworks/$name.xcframework" "$VENDOR/"
done < "$LOCK"
echo "Done. $(du -sh "$VENDOR" | cut -f1) in Vendor/"
