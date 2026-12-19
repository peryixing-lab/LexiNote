#!/usr/bin/env bash
# Unified LexiNote v2.1.0 Release Gate & Artifact Checksum Verifier
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EXPECTED_APP_VERSION="2.1.0"
EXPECTED_HARNESS_VERSION="2.0.0"

echo "=== LexiNote v${EXPECTED_APP_VERSION} Release Gate ==="

# 1. Version parity across HarmonyOS, macOS Info.plist, macOS Xcode project, and Harness
node - "$ROOT" "$EXPECTED_APP_VERSION" "$EXPECTED_HARNESS_VERSION" <<'EOF'
const fs = require('fs');
const path = require('path');

const [root, appVer, harnessVer] = process.argv.slice(2);
const failures = [];

function check(cond, msg) {
  if (cond) {
    console.log(`  [PASS] ${msg}`);
  } else {
    console.error(`  [FAIL] ${msg}`);
    failures.push(msg);
  }
}

const hmApp = JSON.parse(fs.readFileSync(path.join(root, 'LexiNote-HarmonyOS/AppScope/app.json5'), 'utf8'));
check(hmApp.app && hmApp.app.versionName === appVer, `HarmonyOS app.json5 versionName === ${appVer} (got ${hmApp.app?.versionName})`);

const plist = fs.readFileSync(path.join(root, 'LexiNote-macOS/Resources/Info.plist'), 'utf8');
check(plist.includes(`<key>CFBundleShortVersionString</key>\n    <string>${appVer}</string>`), `macOS Info.plist CFBundleShortVersionString === ${appVer}`);

const pbx = fs.readFileSync(path.join(root, 'LexiNote-macOS/LexiNote.xcodeproj/project.pbxproj'), 'utf8');
const mvMatches = pbx.match(/MARKETING_VERSION\s*=\s*([^;]+);/g) || [];
check(mvMatches.length >= 2 && mvMatches.every((m) => m.includes(appVer)), `macOS project.pbxproj MARKETING_VERSION === ${appVer} (${mvMatches.length} configs)`);

const harnessManifest = JSON.parse(fs.readFileSync(path.join(root, 'plugins/harness/manifest.json'), 'utf8'));
check(harnessManifest.version === harnessVer, `Harness manifest.json version === ${harnessVer} (got ${harnessManifest.version})`);
check(harnessManifest.apiVersion === '1.1', `Harness manifest.json apiVersion === 1.1 (got ${harnessManifest.apiVersion})`);

const hmRuntime = fs.readFileSync(path.join(root, 'LexiNote-HarmonyOS/entry/src/main/resources/rawfile/plugin-runtime/runtime.bundle.js'));
const macRuntime = fs.readFileSync(path.join(root, 'LexiNote-macOS/Resources/plugin-runtime/runtime.bundle.js'));
check(Buffer.compare(hmRuntime, macRuntime) === 0, `HarmonyOS & macOS runtime.bundle.js byte-identical (${hmRuntime.length} bytes)`);

if (failures.length > 0) {
  console.error(`\nRelease gate failed with ${failures.length} mismatch(es).`);
  process.exit(1);
}
EOF

# 2. Verify Harness bundle is fresh
echo "▸ Checking Harness 2.0 bundle freshness…"
(cd "$ROOT/plugins/harness" && npm run build:check >/dev/null)
echo "  [PASS] plugins/harness build:check"

# 3. Verify HarmonyOS plugin runtime bundle matches source
echo "▸ Checking HarmonyOS plugin runtime bundle freshness…"
(cd "$ROOT/LexiNote-HarmonyOS" && node scripts/build-plugin-runtime.cjs --check >/dev/null)
echo "  [PASS] LexiNote-HarmonyOS build-plugin-runtime --check"

# 4. Print SHA-256 checksums of available release artifacts
echo "▸ Release artifact SHA-256 checksums:"
ARTIFACTS=(
  "$ROOT/plugins/harness/dist/harness-lexinote-harness.zip"
  "$ROOT/LexiNote-HarmonyOS/entry/build/default/outputs/default/entry-default-signed.hap"
  "$ROOT/LexiNote-HarmonyOS/entry/build/default/outputs/default/entry-default-unsigned.hap"
  "$ROOT/LexiNote-macOS/build/LexiNote.app/Contents/MacOS/LexiNote"
)
for artifact in "${ARTIFACTS[@]}"; do
  if [ -f "$artifact" ]; then
    shasum -a 256 "$artifact" | sed "s|$ROOT/||"
  fi
done

echo "=== RELEASE CHECK 2.1.0 PASS ==="
