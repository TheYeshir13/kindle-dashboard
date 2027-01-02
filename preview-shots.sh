#!/bin/sh
# Screenshot the five preview views at exactly 1072x1448 with Microsoft Edge.
# Set EDGE to the full browser executable path, for example:
#   EDGE='/c/Program Files (x86)/Microsoft/Edge/Application/msedge.exe' sh preview-shots.sh
cd "$(dirname "$0")" || exit 1
: "${EDGE:?Set EDGE to the full path of the Microsoft Edge executable}"
# Edge writes the file only with a Windows-style path on Windows and on some
# builds only with the old --headless mode, not --headless=new.
W=$(pwd -W 2>/dev/null || pwd)
for v in home muell today 10d empty oepnv home-oepnv; do
    rm -f "preview-$v.png"
    shot=$(cygpath -w "$(pwd)/preview-$v.png" 2>/dev/null || echo "$W/preview-$v.png")
    "$EDGE" --headless --hide-scrollbars --window-size=1072,1448 \
        --screenshot="$shot" \
        "file:///$W/preview-$v.html" >/dev/null 2>&1
    # Edge returns before the file lands: wait for it.
    i=0
    while [ $i -lt 20 ] && [ ! -f "preview-$v.png" ]; do sleep 0.5; i=$((i + 1)); done
    [ -f "preview-$v.png" ] && echo "preview-$v.png: $(wc -c < "preview-$v.png") bytes" || echo "preview-$v.png: FAILED"
done
