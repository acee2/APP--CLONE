#!/usr/bin/env bash
# Rebrand the iOS app: display name and bundle id. Usage: apply.sh <RetroArch dir>
set -euo pipefail
RA="$1"
NAME="LeleRetro"
BUNDLE="com.lele.leleretro"
PLIST_FILES=$(grep -rl "CFBundleDisplayName" "$RA/pkg/apple" --include=*.plist || true)
for f in $PLIST_FILES; do
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $NAME" "$f" 2>/dev/null || true
done
sed -i '' "s/PRODUCT_BUNDLE_IDENTIFIER = com.libretro.RetroArchiOS;/PRODUCT_BUNDLE_IDENTIFIER = $BUNDLE;/g" \
  "$RA/pkg/apple/RetroArch.xcodeproj/project.pbxproj" 2>/dev/null || true
echo "Branding applied: $NAME ($BUNDLE)"

# JIT: RetroArch/JITSupport.m already handles debugger detection + ptrace hack.
# Make sure the sideload entitlements keep JIT-related keys (AltStore/SideStore re-sign with your Apple ID).
for e in "$RA/pkg/apple/RetroArch.entitlements" "$RA/pkg/apple/RetroArchCI.entitlements"; do
  [ -f "$e" ] || continue
  /usr/libexec/PlistBuddy -c "Add :get-task-allow bool true" "$e" 2>/dev/null || true
done
