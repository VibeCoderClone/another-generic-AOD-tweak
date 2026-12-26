#!/bin/bash
# Builds a static LuaJIT for iOS arm64e into vendor/luajit. Does nothing if it is there.
# FFI and the JIT compiler are compiled out: scripts must not reach native code,
# and SpringBoard and Settings may not create executable memory.
set -euo pipefail
cd "$(dirname "$0")/.."

COMMIT=b82d612fe6d4d9901e63cb9fb9d7ddd201b03180
OUT="$PWD/vendor/luajit"
[[ -f "$OUT/lib/libluajit.a" && "$(cat "$OUT/commit" 2>/dev/null)" == "$COMMIT" ]] && exit 0

rm -rf "$OUT"
mkdir -p "$OUT/src" "$OUT/lib" "$OUT/include"
git -C "$OUT/src" init -q
git -C "$OUT/src" fetch -q --depth=1 https://github.com/LuaJIT/LuaJIT.git "$COMMIT"
git -C "$OUT/src" checkout -q FETCH_HEAD

if [[ "$(uname)" == Darwin ]]; then
	SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
	CLANG="$(xcrun --sdk iphoneos -f clang)"
	AR="$(xcrun --sdk iphoneos -f ar)"
	STRIP="$(xcrun --sdk iphoneos -f strip)"
	HOST_CC="xcrun --sdk macosx clang"
else
	BIN="${THEOS:?set THEOS}/toolchain/linux/iphone/bin"
	SDK="$(ls -d "$THEOS"/sdks/iPhoneOS*.sdk | sort -V | tail -1)"
	CLANG="$BIN/clang"
	AR="$BIN/llvm-ar"
	STRIP="$BIN/strip"
	# the host tools include ptrauth.h, which gcc doesn't have
	HOST_CC="$CLANG -fuse-ld=/usr/bin/ld"
fi

MAKE="$(command -v gmake || command -v make)"
# a clean environment, so Theos variables (TARGET, CFLAGS...) don't leak in
env -i PATH="$PATH" HOME="$HOME" "$MAKE" -C "$OUT/src/src" libluajit.a \
	HOST_CC="$HOST_CC" TARGET_SYS=iOS BUILDMODE=static \
	CC="$CLANG" CROSS="" \
	TARGET_FLAGS="-target arm64e-apple-ios15.0 -isysroot $SDK" \
	TARGET_LD="$CLANG" TARGET_AR="$AR rcus" TARGET_STRIP="$STRIP" \
	XCFLAGS="-DLUAJIT_DISABLE_FFI -DLUAJIT_DISABLE_JIT"

cp "$OUT/src/src/libluajit.a" "$OUT/lib/"
cp "$OUT"/src/src/{lua.h,lualib.h,lauxlib.h,luaconf.h,luajit.h} "$OUT/include/"
echo "$COMMIT" > "$OUT/commit"
