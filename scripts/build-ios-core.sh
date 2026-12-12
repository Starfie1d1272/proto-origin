#!/bin/sh
set -eu
export PATH="$CARGO_HOME/bin:$PATH"
case "$PLATFORM_NAME" in
    iphoneos) target=aarch64-apple-ios ;;
    iphonesimulator) target=aarch64-apple-ios-sim ;;
    *) echo "Unsupported iOS target: $PLATFORM_NAME" >&2; exit 1 ;;
esac
# 只构建当前平台，避免把 Tauri 桌面依赖和签名步骤带进移动端。
export CARGO_TARGET_DIR="$PROJECT_TEMP_DIR/rust"
cargo build --locked --release --target "$target" --manifest-path "$SRCROOT/../crates/protoorigin-core/Cargo.toml"
cp "$CARGO_TARGET_DIR/$target/release/libprotoorigin_core.a" "$BUILT_PRODUCTS_DIR/"
