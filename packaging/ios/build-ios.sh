#!/bin/sh
# Build the Horizon game for iOS (aarch64-apple-ios) and pack it into Horizon.ipa.
# Cross-compiles from LINUX (no Mac needed): clang-19 + ld64.lld + the iPhoneOS 16.5
# SDK from theos/sdks. On macOS (with Xcode) the same script works too — SDKROOT
# then comes from xcrun.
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
    
    [ -x "$CLANG" ] || { echo "clang-19 not found at $CLANG"; exit 1; }
    [ -d "$SDK" ] || { echo "iPhoneOS SDK not found at $SDK"; exit 1; }
    
    export SDKROOT="$SDK"
    
    # 1. ИСПРАВЛЕНО: ${TARGET} вместо $TARGET16 (фигурные скобки обязательны!)
    # 2. ИСПРАВЛЕНО: Убран -isystem (ломал stdint.h)
    export CC="$CLANG --target=${TARGET}16.0 -isysroot $SDK"
    export CXX="$CLANG --target=${TARGET}16.0 -isysroot $SDK"
    export CFLAGS="--target=${TARGET}16.0 -isysroot $SDK"
    export CXXFLAGS="$CFLAGS"
    export BINDGEN_EXTRA_CLANG_ARGS="--target=${TARGET}16.0 -isysroot $SDK"
    
    # 3. КРИТИЧНО: Заставляем Cargo использовать clang-19 как линкер, а не cc (GCC)
    export CARGO_TARGET_AARCH64_APPLE_IOS_LINKER="$CLANG"
    
    # 4. Флаги линковки: lld, пути к SDK и фреймворкам
    export CARGO_TARGET_AARCH64_APPLE_IOS_RUSTFLAGS="-C link-arg=-fuse-ld=lld -C link-arg=--target=${TARGET}16.0 -C link-arg=-isysroot -C link-arg=$SDK -C link-arg=-L$SDK/usr/lib -C link-arg=-F$SDK/System/Library/Frameworks"
    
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

# --- control build: hello-ios ---
if [ "${HELLO_IOS:-1}" = 1 ]; then
    mkdir -p target/ios-hello
    # Используем те же исправленные флаги для rustc напрямую
    rustc --edition 2021 packaging/ios/hello-ios.rs \
        --target "$TARGET" -o "target/ios-hello/hello-ios" \
        -C linker="$CLANG" \
        -C link-arg=--target=${TARGET}16.0 \
        -C link-arg=--sysroot="$SDKROOT" \
        -C link-arg=-mios-version-min=16.0 \
        -C link-arg=-fuse-ld=lld \
        -C link-arg=-L"$SDK/usr/lib" \
        -C link-arg=-F"$SDK/System/Library/Frameworks" \
        --extern winit="$(ls target/aarch64-apple-ios/*/deps/libwinit*.rlib 2>/dev/null | head -1)" 2>/dev/null \
        || { echo "hello-ios: compiling with deps path"; \
             rustc --edition 2021 packaging/ios/hello-ios.rs --target "$TARGET" \
                 -o target/ios-hello/hello-ios -L target/aarch64-apple-ios/fast/deps \
                 -C linker="$CLANG" -C link-arg=--target=${TARGET}16.0 -C link-arg=--sysroot="$SDKROOT" -C link-arg=-fuse-ld=lld; }
    
    APP2="packaging/ios/hello-ios.app"
    rm -rf "$APP2" && mkdir -p "$APP2"
    cp target/ios-hello/hello-ios "$APP2/hello-ios"
    sed -e 's/horizon-client/hello-ios/; s/CFBundleName<\/key><string>Horizon/CFBundleName<\/key><string>hello-ios/; s/CFBundleDisplayName<\/key><string>Horizon/CFBundleDisplayName<\/key><string>hello-ios/; s/dev\.horizon\.ios/dev.horizon.hello/' \
        "$APP/Info.plist" > "$APP2/Info.plist"
    
    # Пересоздаём staging для hello-ipa
    rm -rf "$STAGING/Payload"
    mkdir -p "$STAGING/Payload"
    cp -R "$APP2" "$STAGING/Payload/"
    (cd "$STAGING" && zip -qry hello-ios.ipa Payload)
    mv "$STAGING/hello-ios.ipa" packaging/ios/hello-ios.ipa
    echo "Built: packaging/ios/hello-ios.ipa (control)"
fi
