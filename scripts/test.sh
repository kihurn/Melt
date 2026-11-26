#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
developer="$(xcode-select -p)"
if [[ "$developer" == */CommandLineTools ]]; then
    swift test --disable-xctest \
        -Xswiftc "-F$developer/Library/Developer/Frameworks" \
        -Xlinker -rpath -Xlinker "$developer/Library/Developer/usr/lib" \
        -Xlinker -rpath -Xlinker "$developer/Library/Developer/Frameworks" "$@"
else
    swift test "$@"
fi
