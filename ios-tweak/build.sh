#!/bin/bash
# Сборка твика (нужен macOS с Xcode). Файл должен называться YMcensure.dylib: именно его
# слабая ссылка (@executable_path/YMcensure.dylib) прописана в базовой IPA (см. base/README.md).
set -euo pipefail
cd "$(dirname "$0")"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
clang -arch arm64 -isysroot "$SDK" -miphoneos-version-min=15.0 -fobjc-arc -O2 -Wall \
  -dynamiclib -framework Foundation -framework JavaScriptCore -framework Security -framework UIKit -framework AVFoundation -framework CoreGraphics -framework QuartzCore -framework MediaPlayer \
  -install_name @executable_path/YMcensure.dylib \
  -o YMcensure.dylib Tweak.m YMCUI.m YMCHistory.m YMCHistoryVC.m YMCRevive.m YMCTheme.m YMCExtras.m fishhook.c
file YMcensure.dylib; ls -l YMcensure.dylib
