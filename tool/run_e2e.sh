#!/usr/bin/env bash
# Runs the Patrol E2E suite (integration_test/app_test.dart) with the
# sign-in test account's credentials.
#
# Looks in two places, in order:
#   1. integration_test/test.env.json (gitignored) — set this up once with
#      `cp integration_test/test.env.json.example integration_test/test.env.json`
#      and fill it in, and every run after that uses it with no network call.
#   2. If that file isn't there, pulls MEHFIL_TEST_EMAIL / MEHFIL_TEST_PASSWORD
#      from the WEBSITE repo's Vercel project env instead (the user already
#      keeps them there) via `vercel env pull`. Needs the Vercel CLI
#      (`npx` fetches it on demand) and either a cached `vercel login` session
#      or a VERCEL_TOKEN env var — see https://vercel.com/account/tokens.
#
# Either way, if no credentials are found anywhere, the suite still runs —
# app_test.dart's sign-in step is skipped, not failed, with nothing set.
set -euo pipefail
cd "$(dirname "$0")/.."

ENV_FILE="integration_test/test.env.json"
WEB_DIR="../mehfil"

if [ -f "$ENV_FILE" ]; then
  echo "run_e2e: using $ENV_FILE"
  exec patrol test --dart-define-from-file="$ENV_FILE" "$@"
fi

if [ ! -d "$WEB_DIR" ]; then
  echo "run_e2e: no $ENV_FILE and no sibling website repo at $WEB_DIR — running with sign-in skipped."
  exec patrol test "$@"
fi

echo "run_e2e: no $ENV_FILE — pulling MEHFIL_TEST_EMAIL/MEHFIL_TEST_PASSWORD from the website's Vercel env."
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TOKEN_ARG=()
if [ -n "${VERCEL_TOKEN:-}" ]; then
  TOKEN_ARG=(--token "$VERCEL_TOKEN")
fi

if ! npx --yes vercel env pull "$TMP_DIR/.env.vercel" --yes --cwd "$WEB_DIR" "${TOKEN_ARG[@]+"${TOKEN_ARG[@]}"}" </dev/null >/dev/null 2>&1; then
  echo "run_e2e: vercel env pull failed (not logged in? run 'npx vercel login' once, or set VERCEL_TOKEN) — running with sign-in skipped."
  exec patrol test "$@"
fi

PULLED_EMAIL="$(grep '^MEHFIL_TEST_EMAIL=' "$TMP_DIR/.env.vercel" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"')"
PULLED_PASSWORD="$(grep '^MEHFIL_TEST_PASSWORD=' "$TMP_DIR/.env.vercel" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"')"

if [ -z "$PULLED_EMAIL" ] || [ -z "$PULLED_PASSWORD" ]; then
  echo "run_e2e: MEHFIL_TEST_EMAIL/MEHFIL_TEST_PASSWORD not set on Vercel either — running with sign-in skipped."
  exec patrol test "$@"
fi

PULLED_JSON="$TMP_DIR/test.env.json"
printf '{"MEHFIL_TEST_EMAIL": "%s", "MEHFIL_TEST_PASSWORD": "%s"}\n' \
  "$PULLED_EMAIL" "$PULLED_PASSWORD" > "$PULLED_JSON"

exec patrol test --dart-define-from-file="$PULLED_JSON" "$@"
