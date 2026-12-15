#!/bin/sh
# swift test with Command Line Tools only (no Xcode): point at the swift-testing framework.
# Build output goes outside the repo: TELLTALE_BUILD or ~/Library/Caches/telltale/build.
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
L=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
exec swift test --scratch-path "${TELLTALE_BUILD:-$HOME/Library/Caches/telltale/build}" \
  -Xswiftc -F -Xswiftc $F -Xlinker -F -Xlinker $F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L "$@"
