#!/bin/sh
set -eu
resources=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
case "$(basename -- "$0")" in
    host-com.google.Chrome) browser=Chrome ;;
    host-com.microsoft.edgemac) browser=Edge ;;
    host-org.mozilla.firefox) browser=Firefox ;;
    *) exit 1 ;;
esac
exec "$resources/../../MacOS/DynamicNotch" --browser-media-host "$browser" "$@"
