#!/usr/bin/env bats
# curl is replaced by a fake that records what it was given. No request leaves the machine.

setup() {
  SCRIPT="$BATS_TEST_DIRNAME/../plugin.sh"
  export FAKE="$BATS_TEST_TMPDIR"
  mkdir -p "$FAKE/bin"
  cat > "$FAKE/bin/curl" <<'CURL'
#!/usr/bin/env bash
n=$(($(cat "$FAKE/count" 2>/dev/null || echo 0) + 1))
echo "$n" > "$FAKE/count"
printf '%s\n' "$@" > "$FAKE/args.$n"
env > "$FAKE/env.$n"
cat > "$FAKE/stdin.$n"
out="" hdr=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --output) out="$2"; shift ;;
    --dump-header) hdr="$2"; shift ;;
    --data-raw) printf '%s' "$2" > "$FAKE/body.$n"; shift ;;
  esac
  shift
done
[ -f "$FAKE/status.$n" ] || exit 7
[ -f "$FAKE/headers.$n" ] && cat "$FAKE/headers.$n" > "$hdr"
cat "$FAKE/response.$n" > "$out"
cat "$FAKE/status.$n"
CURL
  chmod +x "$FAKE/bin/curl"
  export PATH="$FAKE/bin:$PATH"
  export PLUGIN_API_KEY="sb_live_FAKEKEYFORTESTS"
  export PLUGIN_TEXT="Release v1.0.0 is out"
  export SUPABIRD_POLL_SECONDS=0
  export CI_PIPELINE_EVENT=tag CI_FORGE_TYPE=github CI_REPO=octo/acme CI_REPO_NAME=acme \
    CI_REPO_URL=https://github.com/octo/acme CI_COMMIT_TAG=v1.0.0 \
    CI_PIPELINE_FORGE_URL=https://github.com/octo/acme/commit/abc
  reply 1 201 '{"id":"d1"}'
}

reply() {
  printf '%s' "$2" > "$FAKE/status.$1"
  printf '%s' "$3" > "$FAKE/response.$1"
}

step() { run bash "$SCRIPT"; }

has() { [[ "$output" == *"$1"* ]]; }
hasnt() { [[ "$output" != *"$1"* ]]; }
body() { jq -c "${1:-.}" "$FAKE/body.1"; }
text() { jq -r .text "$FAKE/body.1"; }
nothing_sent() { [ ! -e "$FAKE/count" ]; }

@test "saves a draft by default" {
  step
  [ "$status" -eq 0 ]
  has "Saved a draft in SupaBird (id d1)"
  grep -qx "https://api.supabird.io/v1/drafts" "$FAKE/args.1"
  [ "$(body)" = '{"text":"Release v1.0.0 is out"}' ]
}

@test "the default text names the repo, tag and release page" {
  unset PLUGIN_TEXT
  step
  [ "$(text)" = "acme v1.0.0 is out: https://github.com/octo/acme/releases/tag/v1.0.0" ]
}

@test "a release event links to the release the forge sent" {
  unset PLUGIN_TEXT
  CI_PIPELINE_EVENT=release CI_PIPELINE_FORGE_URL=https://forge.example/r/9 step
  [ "$(text)" = "acme v1.0.0 is out: https://forge.example/r/9" ]
}

@test "other forges get the link Woodpecker gives" {
  PLUGIN_TEXT='{link}' CI_FORGE_TYPE=gitlab CI_PIPELINE_FORGE_URL=https://gitlab.com/a/b/-/tags/v1.0.0 step
  [ "$(text)" = "https://gitlab.com/a/b/-/tags/v1.0.0" ]
}

@test "a tag with a slash or space stays a valid link" {
  PLUGIN_TEXT='{link}' CI_COMMIT_TAG='pkg/v1 #2' step
  [ "$(text)" = "https://github.com/octo/acme/releases/tag/pkg/v1%20%232" ]
}

@test "title is the first line of the commit message, message is all of it" {
  PLUGIN_TEXT='{title}|{message}|{short_commit}' CI_COMMIT_SHA=0123456789abcdef \
    CI_COMMIT_MESSAGE=$'Fix "quotes" \\ back\r\n\nBody\n' step
  [ "$(text)" = $'Fix "quotes" \\ back|Fix "quotes" \\ back\n\nBody|01234567' ]
}

@test "a hostile commit message is sent as text: nothing runs, nothing is expanded" {
  msg='$(touch '"$FAKE"'/pwned) `id` ${PLUGIN_API_KEY} {tag} {repo} & \1 "},"post_now":true'
  PLUGIN_TEXT='{message}' CI_COMMIT_MESSAGE="$msg" step
  [ "$status" -eq 0 ]
  [ "$(text)" = "$msg" ]
  [ "$(body 'keys')" = '["text"]' ]
  [ ! -e "$FAKE/pwned" ]
}

@test "a hostile tag is sent as text" {
  PLUGIN_TEXT='{tag}' CI_COMMIT_TAG='v1;$(reboot)&|' step
  [ "$(text)" = 'v1;$(reboot)&|' ]
}

@test "only the listed names are filled, never a secret or other variable" {
  PLUGIN_TEXT='{api_key} {plugin_api_key} {PLUGIN_API_KEY} $CI_REPO ${PLUGIN_API_KEY} {path}' step
  [ "$(text)" = '{api_key} {plugin_api_key} {PLUGIN_API_KEY} $CI_REPO ${PLUGIN_API_KEY} {path}' ]
}

@test "a placeholder without a value sends nothing" {
  unset CI_COMMIT_TAG
  unset PLUGIN_TEXT
  CI_PIPELINE_EVENT=push step
  [ "$status" -eq 0 ]
  has "{tag} has no value in this pipeline (event: push)"
  nothing_sent
}

@test "the key goes to curl on stdin, never as an argument or in its environment" {
  step
  grep -q "Bearer sb_live_FAKEKEYFORTESTS" "$FAKE/stdin.1"
  ! grep -q FAKEKEY "$FAKE/args.1"
  ! grep -q FAKEKEY "$FAKE/env.1"
}

@test "never prints the key, also when traced" {
  run bash -x "$SCRIPT"
  [ "$status" -eq 0 ]
  hasnt FAKEKEY
  rm "$FAKE/count"
  run env SHELLOPTS=xtrace bash "$SCRIPT"
  # xtrace from the environment shows only the lines before 'set +x'
  hasnt "Bearer sb_live"
}

@test "a server answer that repeats the key is blanked" {
  reply 1 401 '{"error":"invalid_api_key","message":"bad key sb_live_FAKEKEYFORTESTS"}'
  step
  hasnt FAKEKEY
  has "********"
}

@test "a malformed key is not echoed and nothing is sent" {
  PLUGIN_API_KEY=$'sb_live_BAD\nurl = "https://evil.example"' step
  has "does not look like"
  hasnt "sb_live_BAD"
  nothing_sent
}

@test "schedules in the next slot when turned on" {
  reply 1 201 '{"id":"p1","scheduled_at":"2030-01-01T09:00:00Z"}'
  PLUGIN_SCHEDULE=true PLUGIN_NETWORKS="x, linkedin" PLUGIN_SOCIAL_SET=acme step
  has "Scheduled in SupaBird (id p1, at 2030-01-01T09:00:00Z)"
  grep -qx "https://api.supabird.io/v1/posts" "$FAKE/args.1"
  [ "$(body)" = '{"text":"Release v1.0.0 is out","social_set":"acme","networks":["x","linkedin"],"next_slot":true}' ]
}

@test "schedules at a given time and never posts now" {
  PLUGIN_SCHEDULE=true PLUGIN_SCHEDULED_AT=2030-01-01T09:00:00Z step
  [ "$(body '[.scheduled_at, .next_slot, .post_now]')" = '["2030-01-01T09:00:00Z",null,null]' ]
}

@test "schedule must be true or false" {
  PLUGIN_SCHEDULE=yes step
  has "'schedule' must be true or false"
  nothing_sent
}

@test "a misspelt fail_on_error fails the step" {
  PLUGIN_FAIL_ON_ERROR=yes step
  [ "$status" -ne 0 ]
  nothing_sent
}

@test "scheduled_at without schedule sends nothing" {
  PLUGIN_SCHEDULED_AT=2030-01-01T09:00:00Z step
  [ "$status" -eq 0 ]
  has "needs 'schedule: true'"
  nothing_sent
}

@test "an unknown network sends nothing" {
  PLUGIN_NETWORKS="x,myspace" step
  has "'networks' takes"
  nothing_sent
}

@test "an API error only warns by default" {
  reply 1 402 '{"error":"plan_required","message":"Pro or trial needed"}'
  step
  [ "$status" -eq 0 ]
  has "HTTP 402 plan_required: Pro or trial needed"
  has "paid plan or free trial"
  has "The pipeline goes on"
}

@test "an API error fails the pipeline with fail_on_error" {
  reply 1 409 '{"error":"social_set_required","message":"Choose one"}'
  PLUGIN_FAIL_ON_ERROR=true step
  [ "$status" -ne 0 ]
  has "'social_set' setting"
}

@test "a 429 is retried after Retry-After" {
  reply 1 429 '{"error":"rate_limited","message":"slow down"}'
  printf 'HTTP/2 429\r\nretry-after: 0\r\n' > "$FAKE/headers.1"
  reply 2 201 '{"id":"d2"}'
  step
  has "trying again in 0s"
  has "Saved a draft in SupaBird (id d2)"
}

@test "a 429 gives up after two retries" {
  for n in 1 2 3; do
    reply $n 429 '{"error":"rate_limited","message":"slow down"}'
    printf 'Retry-After: 0\r\n' > "$FAKE/headers.$n"
  done
  step
  [ "$(cat "$FAKE/count")" = 3 ]
  has "HTTP 429 rate_limited"
}

@test "a network failure only warns" {
  rm "$FAKE/status.1"
  step
  [ "$status" -eq 0 ]
  has "did not finish"
}

@test "an answer that is not JSON only warns" {
  reply 1 502 '<html>bad gateway</html>'
  step
  [ "$status" -eq 0 ]
  has "HTTP 502"
}

@test "a missing key warns, or fails when asked" {
  unset PLUGIN_API_KEY
  step
  [ "$status" -eq 0 ]
  has "'api_key' is empty"
  PLUGIN_FAIL_ON_ERROR=true step
  [ "$status" -ne 0 ]
  nothing_sent
}

@test "shows the draft's network warnings" {
  reply 1 201 '{"id":"d1","warnings":[{"network":"instagram","message":"needs media"}]}'
  step
  has "Warning, instagram: needs media"
}

@test "follows a 202 job until it completes" {
  reply 1 202 '{"job_id":"j1"}'
  reply 2 200 '{"status":"completed","result":{"id":"p9"}}'
  PLUGIN_SCHEDULE=true step
  has "Scheduled in SupaBird (id p9)"
  grep -qx "https://api.supabird.io/v1/jobs/j1" "$FAKE/args.2"
}
