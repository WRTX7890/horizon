#!/bin/sh
# Build the Horizon game for iOS (aarch64-apple-ios) and pack it into Horizon.ipa.
# Cross-compiles from LINUX (no Mac needed): clang-19 + ld64.lld + the iPhoneOS 16.5
# SDK from theos/sdks. On macOS (with Xcode) the same script works too — SDKROOT
# then comes from xcrun.
#
# Env knobs (set by .github/workflows/ios.yml):
#   PROFILE   fast (default) | release | dev
#   SDK       path to the iPhoneOS SDK (Linux: theos/sdks checkout; macOS: xcrun)
#   CLANG     path to clang-19 (Linux: /usr/lib/llvm-19/bin/clang-19)
set -eu
cd "$(dirname "$0")/../.."

TARGET=aarch64-apple-ios
PROFILE="${PROFILE:-fast}"
OUT="target/$TARGET/$([ "$PROFILE" = dev ] && echo debug || echo "$PROFILE")"
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}"

# --- toolchain: macOS uses Xcode; Linux uses clang-19 + ld64.lld + theos SDK ---
if [ "$(uname)" = Darwin ]; then
    export SDKROOT="${SDKROOT:-$(xcrun --sdk iphoneos --show-sdk-path)}"
else
    SDK="${SDK:-$HOME/sdks/iPhoneOS16.5.sdk}"
    CLANG="${CLANG:-/usr/lib/llvm-19/bin/clang-19}"
    LLVM_BIN="$(dirname "$CLANG")"
    [ -x "$CLANG" ] || { echo "clang-19 not found at $CLANG (apt install clang-19 lld-19 llvm-19 libclang-common-19-dev)"; exit 1; }
    [ -d "$SDK" ] || { echo "iPhoneOS SDK not found at $SDK (git clone theos/sdks)"; exit 1; }
    export SDKROOT="$SDK"
    # cc-rs crates (libmimalloc-sys, objc2, bindgen) compile C for iOS through these:
    export CC="$CLANG --target=$TARGET16.0 -isysroot $SDK"
    export CXX="$CLANG --target=$TARGET16.0 -isysroot $SDK"
    # No -isystem for clang builtins: it breaks stdint include_next into the SDK
    export CFLAGS="--target=$TARGET16.0 -isysroot $SDK"
    export CXXFLAGS="$CFLAGS"
    export BINDGEN_EXTRA_CLANG_ARGS="--target=$TARGET16.0 -isysroot $SDK"
    export AR="$LLVM_BIN/llvm-ar" RANLIB="$LLVM_BIN/llvm-ranlib"
    export CARGO_SDK_SYSROOT="$SDK"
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

# --- .ipa: Payload/Horizon.app zipped flat, unsigned (Xcode re-signs on install) ---
IPA="packaging/ios/Horizon.ipa"
rm -f "$IPA"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
mkdir -p "$STAGING/Payload"
cp -R "$APP" "$STAGING/Payload/"
(cd "$STAGING" && zip -qry Horizon.ipa Payload)
mv "$STAGING/Horizon.ipa" "$IPA"
echo "Built: $IPA ($(du -h "$IPA" | cut -f1))"

# --- control build: hello-ios (winit minimum), packed the same way ---
# If this .ipa runs and the game's does not, the failure is in game startup
# code; if it also dies, the .ipa packing or the signature is at fault.
if [ "${HELLO_IOS:-1}" = 1 ]; then
    mkdir -p target/ios-hello
    rustc --edition 2021 packaging/ios/hello-ios.rs \
        --target "$TARGET" -o "target/ios-hello/hello-ios" \
        -C linker="$(command -v clang-19)" \
        -C link-arg=--target=aarch64-apple-ios16.0 \
        -C link-arg=--sysroot="$SDKROOT" \
        -C link-arg=-mios-version-min=16.0 \
        -C link-arg=-fuse-ld=lld \
        --extern winit="$(ls target/aarch64-apple-ios/*/deps/libwinit*.rlib 2>/dev/null | head -1)" 2>/dev/null \
        || { echo "hello-ios: no prebuilt winit rlib, compiling from source"; \
             mkdir -p target/ios-hello/vendor && cd target/ios-hello/vendor; \
             [ -d winit ] || cargo fetch --manifest-path ../../.. >/dev/null 2>&1; \
             cd - >/dev/null; \
             rustc --edition 2021 packaging/ios/hello-ios.rs --target "$TARGET" \
                 -o target/ios-hello/hello-ios -L target/aarch64-apple-ios/fast/deps; }
    APP2="packaging/ios/hello-ios.app"
    rm -rf "$APP2" && mkdir -p "$APP2"
    cp target/ios-hello/hello-ios "$APP2/hello-ios"
    sed -e 's/horizon-client/hello-ios/; s/CFBundleName<\/string>Horizon<\/string>/CFBundleName<\/string>hello-ios<\/string>/; s/CFBundleDisplayName<\/string>Horizon<\/string>/CFBundleDisplayName<\/string>hello-ios<\/string>/; s/dev\.horizon\.ios/dev.horizon.hello/' \
        "$APP/Info.plist" > "$APP2/Info.plist"
    (cd "$STAGING" && rm -rf Payload && cp -R "$APP2" Payload/ && zip -qry hello-ios.ipa Payload)
    mv "$STAGING/hello-ios.ipa" packaging/ios/hello-ios.ipa
    echo "Built: packaging/ios/hello-ios.ipa (control)"
fi
