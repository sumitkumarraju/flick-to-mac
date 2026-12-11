#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output_dir="${1:-$project_root/dist}"
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"
build_dir="$(mktemp -d)"
trap 'python3 -c "from pathlib import Path; import shutil, sys; shutil.rmtree(Path(sys.argv[1]))" "$build_dir"' EXIT

xcodebuild \
  -project "$project_root/Flick.xcodeproj" \
  -scheme 'Flick Mac' \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$build_dir" \
  'ARCHS=arm64 x86_64' \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY=- \
  build

app="$build_dir/Build/Products/Release/Flick Receiver.app"
install -m 644 "$project_root/LICENSE" "$app/Contents/Resources/Flick-License.txt"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
architectures=" $(xcrun lipo -archs "$app/Contents/MacOS/Flick Receiver") "
if [[ "$architectures" != *' arm64 '* || "$architectures" != *' x86_64 '* ]]; then
  printf 'Expected an Apple silicon and Intel build, got:%s\n' "$architectures" >&2
  exit 1
fi
archive='Flick-Receiver-macOS-universal.zip'
ditto -c -k --keepParent "$app" "$build_dir/$archive"
mv "$build_dir/$archive" "$output_dir/$archive"
(cd "$output_dir" && shasum -a 256 "$archive" > SHA256SUMS.txt)
printf 'Wrote %s\n' "$output_dir/$archive"
