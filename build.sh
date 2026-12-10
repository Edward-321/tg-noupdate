#!/bin/bash
# 本地编译（需要 macOS + Xcode，iPhoneOS SDK）
set -e
cd "$(dirname "$0")"
xcrun -sdk iphoneos clang -arch arm64 -dynamiclib -fobjc-arc \
  -framework Foundation -framework UIKit \
  -install_name "@rpath/TGNoUpdate.dylib" \
  -miphoneos-version-min=14.0 \
  Tweak/TGNoUpdate.m -o TGNoUpdate.dylib
codesign --force --sign - TGNoUpdate.dylib
echo "✅ 生成 TGNoUpdate.dylib"
