#!/bin/bash
# Opens two side-by-side host setup screens for desktop testing.
cd "$(dirname "$0")/.."
LOVE=/Applications/love.app/Contents/MacOS/love
$LOVE src play 1 &
$LOVE src play 2 &
wait
