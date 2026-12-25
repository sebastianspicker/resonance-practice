#!/usr/bin/env bash
# Recreate the app screenshots in demo/site/screenshots from the deterministic capture build.
#
# Uses its own simulators ("Resonance Screenshots …"), which it creates when missing and shuts down
# afterwards. No other simulator is changed. The app runs on an in-memory store without a server.
# Usage: ./scripts/demo/capture-screenshots.sh [output-directory]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUTPUT_DIR="${1:-$ROOT_DIR/demo/site/screenshots}"
PROJECT="$ROOT_DIR/ios/ResonanceApp/ResonanceApp.xcodeproj"
BUNDLE_ID="edu.university.resonance"
PHONE_TYPE="${SCREENSHOT_PHONE_TYPE:-iPhone 16}"
TABLET_TYPE="${SCREENSHOT_TABLET_TYPE:-iPad Air 11-inch (M2)}"
SETTLE_SECONDS="${SCREENSHOT_SETTLE_SECONDS:-4}"

fail() {
	echo "Screenshots not captured: $*" >&2
	exit 1
}

for tool in xcodebuild xcrun jq; do
	command -v "$tool" >/dev/null || fail "$tool is not installed."
done
mkdir -p "$OUTPUT_DIR"

BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/resonance-screenshots.XXXXXX")"
BOOTED=()
cleanup() {
	local device
	for device in ${BOOTED[@]+"${BOOTED[@]}"}; do
		xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
	done
	rm -rf "$BUILD_DIR"
}
trap cleanup EXIT

# Prints the ID of our simulator for a device type and creates it when missing.
simulator() {
	local type="$1" name="Resonance Screenshots $1" id
	id="$(xcrun simctl list devices available -j |
		jq -r --arg name "$name" '[.devices[][] | select(.name == $name)][0].udid // empty')"
	if [[ -z "$id" ]]; then
		id="$(xcrun simctl create "$name" "$type")" ||
			fail "no device type \"$type\"; choose one from: xcrun simctl list devicetypes"
	fi
	echo "$id"
}

prepare() {
	local device="$1"
	xcrun simctl bootstatus "$device" -b >/dev/null
	xcrun simctl status_bar "$device" override --time "16:30" --batteryState charged --batteryLevel 100 \
		--wifiBars 3 --cellularBars 4
	xcrun simctl install "$device" "$APP"
	xcrun simctl privacy "$device" revoke microphone "$BUNDLE_ID"
}

# capture <device> <file> <role> <screen> [appearance] [text size]
capture() {
	local device="$1" file="$2" role="$3" screen="$4" appearance="${5:-light}" size="${6:-large}"
	xcrun simctl ui "$device" appearance "$appearance"
	xcrun simctl ui "$device" content_size "$size"
	SIMCTL_CHILD_RESONANCE_SCREENSHOT_MODE=1 \
		SIMCTL_CHILD_RESONANCE_SCREENSHOT_ROLE="$role" \
		SIMCTL_CHILD_RESONANCE_SCREENSHOT_SCREEN="$screen" \
		xcrun simctl launch --terminate-running-process "$device" "$BUNDLE_ID" \
		-AppleLanguages "(en)" -AppleLocale "en_GB" >/dev/null
	sleep "$SETTLE_SECONDS"
	xcrun simctl io "$device" screenshot --type=png "$BUILD_DIR/$file" >/dev/null 2>"$BUILD_DIR/screenshot.log" ||
		fail "no screenshot of $file: $(cat "$BUILD_DIR/screenshot.log")"
	echo "- $file"
}

echo "Building the capture configuration..."
# shellcheck disable=SC2016 # $(inherited) is an xcodebuild build-setting macro
xcodebuild -project "$PROJECT" -scheme ResonanceApp -configuration Debug \
	-destination 'generic/platform=iOS Simulator' -derivedDataPath "$BUILD_DIR/DerivedData" \
	'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG RESONANCE_SCREENSHOTS' build -quiet
APP="$BUILD_DIR/DerivedData/Build/Products/Debug-iphonesimulator/ResonanceApp.app"
[[ -d "$APP" ]] || fail "the build produced no app at $APP."

PHONE="$(simulator "$PHONE_TYPE")"
BOOTED+=("$PHONE")
TABLET="$(simulator "$TABLET_TYPE")"
BOOTED+=("$TABLET")
echo "Starting simulators..."
prepare "$PHONE"
prepare "$TABLET"

echo "Capturing..."
capture "$PHONE" iphone-prepare.png student new-entry
capture "$PHONE" iphone-record-permission.png student practice-record
capture "$PHONE" iphone-reflect.png student practice-reflect
capture "$PHONE" iphone-reflect-dark.png student practice-reflect dark
capture "$PHONE" iphone-reflect-large-text.png student practice-reflect light accessibility-large
capture "$PHONE" iphone-review.png student practice-review
capture "$PHONE" iphone-queued.png student practice-queued
capture "$PHONE" iphone-submitted.png student practice-submitted
capture "$PHONE" iphone-feedback.png student reviewed-feedback
capture "$TABLET" ipad-reflect.png student practice-reflect
capture "$TABLET" ipad-review.png teacher feedback-editor

# Replace the published images only when all of them exist.
cp "$BUILD_DIR"/*.png "$OUTPUT_DIR/"
echo "Saved to $OUTPUT_DIR. Look at every image before you commit it."
