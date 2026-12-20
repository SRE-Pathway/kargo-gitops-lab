#!/usr/bin/env bash
# Lab 03: the hand-made Argo CD app serves Home Depot's dev overlay on its own hostname.
source "$(dirname "$0")/../../tests/lib.sh"
URL=https://app.dev.homedepot.localtest.me/
eventually 180 5 -- lab_curl "$URL" || fail "$URL not serving"
body="$(lab_curl "$URL")"
assert_contains "$body" "client=homedepot env=dev" "Home Depot dev overlay served at $URL"
