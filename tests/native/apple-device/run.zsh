#!/bin/zsh
# Physical devices only. This builds a separate app with no account service.
set -eu
umask 077
: "${CARRY_QA_TEAM:?Set the Apple development team for Carry QA}"
: "${CARRY_QA_DEVICE:?Set the paired physical device UDID}"
cd "$(dirname "$0")/../../.."
storage=(testWriteAndRecover testReopenAndRecoverDrawing testColdDrawing testColdDocument testColdProposal testColdCaptures testColdPortableCopies)
case "${1:-all}" in
    all) checks=("${storage[@]}" testGridResizeAndHistory);;
    --canvas-only) checks=(testGridResizeAndHistory);;
    --ink-receipt) checks=(testRecordLocalInk testReopenLocalInk);;
    *) echo 'Usage: run.zsh [--canvas-only|--ink-receipt]' >&2; exit 2;;
esac
mkdir -p tmp
root="$(mktemp -d "$PWD/tmp/apple-qa-XXXXXXXX")"
mkdir -p "$root/DeviceTests"
CARRY_QA_ART=1 CARRY_QA_DEVICE_RUN="${root:t}" node --test tests/submission.test.ts >"$root/examples.log" 2>&1
for name in clean.pdf annotated.pdf editable.zip; do
    test -s "$root/examples/$name"
    cp "$root/examples/$name" "$root/DeviceTests/"
done
cp -R apple/Carry "$root/"
cp tests/native/apple-device/{DeviceStorageTests,DeviceCanvas}.swift "$root/DeviceTests/"
if [[ "${1:-all}" = --ink-receipt ]]; then
    cp tests/native/apple-device/DeviceInkReceipt.swift "$root/DeviceTests/"
fi
sed -e '/^  CarryTests:/,$d' -e 's/^name: Carry$/name: CarryQA/' \
    -e 's|CARRY_ORIGIN: ""|CARRY_ORIGIN: "https://qa.carry.invalid"|' \
    -e 's|CARRY_SCHEME: .*|CARRY_SCHEME: carrynotes-qa|' \
    -e 's|PRODUCT_BUNDLE_IDENTIFIER: .*|PRODUCT_BUNDLE_IDENTIFIER: app.carrynotes.workspace.qa|' \
    -e 's|CFBundleDisplayName: Carry$|CFBundleDisplayName: Carry QA|' apple/project.yml > "$root/project.yml"
cat >> "$root/project.yml" <<'TARGET'
  DeviceTests:
    platform: iOS
    type: bundle.unit-test
    sources: [DeviceTests]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: app.carrynotes.workspace.qa.tests
    dependencies:
      - target: Carry
schemes:
  CarryQA:
    build:
      targets:
        Carry: all
    test:
      targets: [DeviceTests]
TARGET
echo "Private build and results in $root"
xcodegen generate --spec "$root/project.yml" > "$root/generation.log"
destination="platform=iOS,id=$CARRY_QA_DEVICE"
xcodebuild build-for-testing -jobs 2 -project "$root/CarryQA.xcodeproj" -scheme CarryQA \
    -configuration Debug -destination "$destination" -derivedDataPath "$root/derived" \
    DEVELOPMENT_TEAM="$CARRY_QA_TEAM" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    > "$root/build.log" 2>&1
products="$root/derived/Build/Products"
app="$products/Debug-iphoneos/Carry.app"
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = app.carrynotes.workspace.qa
test "$(plutil -extract CFBundleDisplayName raw "$app/Info.plist")" = "Carry QA"
test "$(plutil -extract CarryOrigin raw "$app/Info.plist")" = https://qa.carry.invalid
test "$(plutil -extract CarryCallback raw "$app/Info.plist")" = carrynotes-qa
test "$(plutil -extract CFBundleIdentifier raw "$app/PlugIns/DeviceTests.xctest/Info.plist")" = app.carrynotes.workspace.qa.tests
codesign --verify --strict --deep "$app"
files=("$products"/CarryQA_*.xctestrun)
test "$#files" = 1
for name in "${checks[@]}"; do
    xcodebuild test-without-building -xctestrun "$files[1]" -destination "$destination" \
        -only-testing:DeviceTests/DeviceStorageTests/"$name" -parallel-testing-enabled NO \
        -resultBundlePath "$root/$name.xcresult" > "$root/$name.log" 2>&1
    grep -E "Test Case .*$name.*passed" "$root/$name.log"
    if [[ "$name" = testRecordLocalInk || "$name" = testReopenLocalInk ]]; then
        grep 'QA ink ·' "$root/$name.log"
    fi
    if [[ "$name" = testGridResizeAndHistory ]]; then
        xcrun xcresulttool export attachments --path "$root/$name.xcresult" --output-path "$root/grid" > "$root/attachments.log"
        node tests/native/grid.ts "$root/grid" --viewport
    fi
done
