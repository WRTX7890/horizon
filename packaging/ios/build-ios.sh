#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."

TARGET=aarch64-apple-ios
PROFILE="${PROFILE:-fast}"
OUT="target/$TARGET/$([ "$PROFILE" = dev ] && echo debug || echo "$PROFILE")"
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}"

if [ "$(uname)" = Darwin ]; then
    export SDKROOT="${SDKROOT:-$(xcrun --sdk iphoneos --show-sdk-path)}"
else
    SDK="${SDK:-$HOME/sdks/iPhoneOS16.5.sdk}"
    CLANG="${CLANG:-/usr/lib/llvm-19/bin/clang-19}"
    LLVM_BIN="$(dirname "$CLANG")"
    
    [ -x "$CLANG" ] || { echo "clang-19 not found at $CLANG"; exit 1; }
    [ -d "$SDK" ] || { echo "iPhoneOS SDK not found at $SDK"; exit 1; }
    
    export SDKROOT="$SDK"
    
    # 1. FIX: ${TARGET} instead of $TARGET16
    # 2. FIX: Removed -isystem (breaks stdint include_next)
    export CC="$CLANG --target=${TARGET}16.0 -isysroot $SDK"
    export CXX="$CLANG --target=${TARGET}16.0 -isysroot $SDK"
    export CFLAGS="--target=${TARGET}16.0 -isysroot $SDK"
    export CXXFLAGS="$CFLAGS"
    export BINDGEN_EXTRA_CLANG_ARGS="--target=${TARGET}16.0 -isysroot $SDK"
    
    # 3. FIX: Force Cargo to use clang-19 for linking (not cc/gcc)
    export CARGO_TARGET_AARCH64_APPLE_IOS_LINKER="$CLANG"
    
    # 4. FIX: Pass SDK paths via RUSTFLAGS env var (replaces broken TOML var)
    # Includes -F for Frameworks so linker finds UIKit/Metal
    export CARGO_TARGET_AARCH64_APPLE_IOS_RUSTFLAGS="-C link-arg=-fuse-ld=lld -C link-arg=--target=${TARGET}16.0 -C link-arg=-isysroot -C link-arg=$SDK -C link-arg=-L$SDK/usr/lib -C link-arg=-F$SDK/System/Library/Frameworks"
    
    export AR="$LLVM_BIN/llvm-ar" RANLIB="$LLVM_BIN/llvm-ranlib"
    export PATH="$LLVM_BIN:$PATH"
fi

cargo build --target "$TARGET" --profile "$PROFILE" -p horizon-game \
    --no-default-features --features audio,controllers

# --- .app bundle ---
APP="packaging/ios/Horizon.app"
rm -rf "$APP"
mkdir -p "$APP"
cp "$OUT/horizon-client" "$APP/horizon-client"

cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>horizon-client</string>
    <key>CFBundleIdentifier</key><string>dev.horizon.ios</string>
    <key>CFBundleName</key><string>Horizon</string>
    <key>CFBundleDisplayName</key><string>Horizon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>MinimumOSVersion</key><string>16.0</string>
    <key>UIRequiresFullScreen</key><true/>
    <key>UIStatusBarHidden</key><true/>
    <key>UIFileSharingEnabled</key><true/>
    <key>LSSupportsOpeningDocumentsInPlace</key><true/>
    <key>UISupportedInterfaceOrientations</key>
    <array>
        <string>UIInterfaceOrientationLandscapeLeft</string>
        <string>UIInterfaceOrientationLandscapeRight</string>
    </array>
    <key>UIDeviceFamily</key><array><integer>2</integer></array>
</dict>
</plist>
PLIST

# --- .ipa ---
IPA="packaging/ios/Horizon.ipa"
rm -f "$IPA"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
mkdir -p "$STAGING/Payload"
cp -R "$APP" "$STAGING/Payload/"
(cd "$STAGING" && zip -qry Horizon.ipa Payload)
mv "$STAGING/Horizon.ipa" "$IPA"
echo "Built: $IPA ($(du -h "$IPA" | cut -f1))"
