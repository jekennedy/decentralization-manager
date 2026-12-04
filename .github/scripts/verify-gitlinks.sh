#!/usr/bin/env bash
# Run from a clone containing BitSafe commit 9ff0b7e7. Uses a fresh project for each build.
set -euo pipefail

sdk=${1:?Usage: verify-gitlinks.sh 3.4.11|3.5.1}
case "$sdk" in
  3.4.11) package=governance-core; dar=splice-util-0.1.4.dar ;;
  3.5.1) package=governance-utility-onboarding; dar=splice-api-token-holding-v1-1.0.0.dar ;;
  *) echo "Unsupported SDK: $sdk" >&2; exit 2 ;;
esac

base=9ff0b7e7bb926643f050a622280cc27a29789b58
splice=9e496284681df7b5512cfeeed5e61958f4cbc427
action=governance-action-v1-0.1.0.dar
repo=$(git rev-parse --show-toplevel)
dpm=${DPM_BIN:-$(command -v dpm || true)}
if [[ -z "$dpm" ]]; then dpm="$HOME/.dpm/bin/dpm"; fi
"$dpm" --version

scratch=$(mktemp -d "${TMPDIR:-/tmp}/bitsafe-gitlinks.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
for variant in local gitlink; do
  dir="$scratch/$variant"
  mkdir "$dir"
  git -C "$repo" archive "$base" "daml/$package" daml/dars "releases/v1/$action" | tar -x -C "$dir"
  mkdir -p "$dir/daml/governance-action-v1/.daml/dist"
  cp "$dir/releases/v1/$action" "$dir/daml/governance-action-v1/.daml/dist/"
done

cd "$scratch/local/daml/$package"
echo "Local DAR control: $package, SDK $sdk"
"$dpm" install package
"$dpm" build

cd "$scratch/gitlink/daml/$package"
python3 - "$dar" "$splice" <<'PY'
import sys
from pathlib import Path
dar, commit = sys.argv[1:]
manifest = Path("daml.yaml")
text = manifest.read_text()
old = "  - ../dars/" + dar + "\n"
assert text.count(old) == 1, "Expected a single local reference"
new = f"  - git:github.com/canton-network/splice#{commit}?path=daml/dars/{dar}\n"
manifest.write_text(text.replace(old, new))
(Path("../dars") / dar).unlink()
PY

echo "Gitlink: $package, SDK $sdk"
"$dpm" install package
"$dpm" resolve -o json > "$scratch/resolution.json"
python3 - "$scratch/resolution.json" "$dar" "$scratch/local/daml/dars/$dar" "$sdk" <<'PY'
import json, sys
from pathlib import Path
resolution, dar, original, sdk = sys.argv[1:]
data = {key.lower(): value for key, value in json.loads(Path(resolution).read_text()).items()}
package = {key.lower(): value for key, value in data["packages"][str(Path.cwd())].items()}
assert package.get("sdkversion", package.get("sdk-version")) == sdk, package
paths = package["imports"]["resolved-data-dependencies"]
matches = [Path(p) for p in paths if Path(p).name == dar]
assert len(matches) == 1 and matches[0].is_absolute(), matches
assert matches[0].read_bytes() == Path(original).read_bytes(), matches[0]
print(f"Verified dpm resolved {dar} to a byte-identical file: {matches[0]}", flush=True)
PY
"$dpm" build
echo "Gitlink build passed for $package on SDK $sdk."
