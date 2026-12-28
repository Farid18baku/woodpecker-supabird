#!/usr/bin/env bash
# Woodpecker plugin: sends one message to SupaBird, as a draft or (when asked) a scheduled post.
# It never posts at once. Settings and CI values are data only: nothing is evaluated, no file of the
# workspace is read, and the address the key is sent to can't be changed.

# Keep the API key out of the log, also when the shell traces.
set +x
set -u

API="https://api.supabird.io"
DEFAULT_TEXT='{repo_name} {tag} is out: {link}'

# The key leaves the environment at once, so no program started here inherits it.
key="${PLUGIN_API_KEY:-}"
unset PLUGIN_API_KEY

# Prints a line with the key blanked out, in case a server answer repeats it.
say() {
  local line="$*"
  [ -z "$key" ] || line="${line//"$key"/********}"
  printf '%s\n' "$line"
}

fail() {
  say "SupaBird: $*" >&2
  exit 1
}

# boolean NAME VALUE; true, false or empty (false)
boolean() {
  case "$2" in
    true) return 0 ;;
    false | "") return 1 ;;
    *) fail "'$1' must be true or false." ;;
  esac
}

# Fills the {placeholders} from a fixed list of CI_* values, in one pass: what a commit message or
# tag contains is never expanded again. Prints {"text": ..., "empty": [names with no value]}.
fill() {
  jq -cn --arg template "$1" '
    def env_(n): env[n] // "";
    (env_("CI_COMMIT_TAG")) as $tag
    | (if env_("CI_PIPELINE_EVENT") != "release" and $tag != "" and env_("CI_FORGE_TYPE") == "github"
          and env_("CI_REPO_URL") != ""
       then env_("CI_REPO_URL") + "/releases/tag/" + ($tag | @uri | gsub("%2F"; "/"))
       else env_("CI_PIPELINE_FORGE_URL") end) as $link
    | {
        repo: env_("CI_REPO"),
        repo_name: env_("CI_REPO_NAME"),
        owner: env_("CI_REPO_OWNER"),
        repo_url: env_("CI_REPO_URL"),
        tag: $tag,
        release_title: env_("CI_PIPELINE_RELEASE_TITLE"),
        link: $link,
        pipeline_url: env_("CI_PIPELINE_URL"),
        pipeline_number: env_("CI_PIPELINE_NUMBER"),
        branch: env_("CI_COMMIT_BRANCH"),
        commit: env_("CI_COMMIT_SHA"),
        short_commit: (env_("CI_COMMIT_SHA") | .[0:8]),
        message: (env_("CI_COMMIT_MESSAGE") | gsub("\r"; "") | sub("\\s+$"; "")),
        title: (env_("CI_COMMIT_MESSAGE") | split("\n") | (.[0] // "") | sub("\\s+$"; "")),
        author: env_("CI_COMMIT_AUTHOR")
      } as $vars
    | {
        text: ($template | gsub("\\{(?<n>[a-z_]+)\\}"; .n as $n | if $vars | has($n) then $vars[$n] else "{" + $n + "}" end)),
        empty: ([$template | scan("\\{([a-z_]+)\\}") | .[0] | . as $n
                 | select(($vars | has($n)) and $vars[$n] == "")] | unique)
      }'
}

# request METHOD PATH [JSON]; sets $status, writes the answer to $response. Waits and tries again
# when SupaBird answers 429 (the request was not processed then).
request() {
  local data=() tries=0 wait
  if [ -n "${3:-}" ]; then
    data=(--header "Content-Type: application/json" --data-raw "$3")
  fi
  while :; do
    status="$(printf 'header = "Authorization: Bearer %s"\n' "$key" |
      curl --disable --config - --silent --show-error --max-time 60 \
        --request "$1" ${data[@]+"${data[@]}"} --dump-header "$headers" \
        --output "$response" --write-out '%{http_code}' "$API$2")" || return 1
    [ "$status" = "429" ] && [ "$tries" -lt 2 ] || return 0
    wait="$(sed -n 's/^[Rr]etry-[Aa]fter: *\([0-9]\{1,4\}\).*/\1/p' "$headers" | head -n 1)"
    wait="${wait:-10}"
    [ "$wait" -le 90 ] || return 0
    say "SupaBird: rate limit reached, trying again in ${wait}s."
    sleep "$wait"
    tries=$((tries + 1))
  done
}

field() {
  jq -r "$1 // empty" "$response" 2>/dev/null || true
}

api_error() {
  local hint=""
  case "$(field .error)" in
    plan_required) hint=" A SupaBird paid plan or free trial is needed." ;;
    social_set_required) hint=" Your account has several social sets: choose one with the 'social_set' setting." ;;
    invalid_api_key) hint=" Check the secret behind 'api_key'." ;;
    rate_limited) hint=" Too many requests: run the step again later." ;;
  esac
  fail "HTTP $1 $(field .error): $(field .message)$hint"
}

main() {
  # Draft unless scheduling is turned on
  local path="/v1/drafts" at="${PLUGIN_SCHEDULED_AT:-}"
  if boolean schedule "${PLUGIN_SCHEDULE:-}"; then
    path="/v1/posts"
  else
    [ -z "$at" ] || fail "'scheduled_at' needs 'schedule: true'."
  fi

  local filled text empty
  filled="$(fill "${PLUGIN_TEXT:-$DEFAULT_TEXT}")" || fail "could not fill in the text."
  text="$(jq -r .text <<<"$filled")"
  empty="$(jq -r '.empty | map("{" + . + "}") | join(", ")' <<<"$filled")"
  [ -z "$empty" ] ||
    fail "$empty has no value in this pipeline (event: ${CI_PIPELINE_EVENT:-unknown}). Nothing was sent. Change 'text' or run the step on a tag or release."
  [[ "$text" =~ [^[:space:]] ]] || fail "the message is empty. Set 'text'."

  local body list
  body="$(jq -n --arg text "$text" --arg set "${PLUGIN_SOCIAL_SET:-}" \
    '{text: $text} + (if $set == "" then {} else {social_set: $set} end)')" || fail "could not build the request."
  if [ -n "${PLUGIN_NETWORKS:-}" ]; then
    list="$(jq -cn --arg n "$PLUGIN_NETWORKS" '$n | split(",") | map(gsub("\\s"; "")) | map(select(. != ""))')"
    jq -e 'length > 0 and all(IN("x", "linkedin", "threads", "bluesky", "instagram", "tiktok", "facebook", "all"))' <<<"$list" >/dev/null ||
      fail "'networks' takes x, linkedin, threads, bluesky, instagram, tiktok, facebook or all."
    body="$(jq --argjson networks "$list" '. + {networks: $networks}' <<<"$body")"
  fi
  if [ "$path" = "/v1/posts" ]; then
    if [ -n "$at" ]; then
      body="$(jq --arg at "$at" '. + {scheduled_at: $at}' <<<"$body")"
    else
      body="$(jq '. + {next_slot: true}' <<<"$body")"
    fi
  fi

  [ -n "$key" ] || fail "'api_key' is empty. Set it with from_secret."
  [[ "$key" =~ ^[A-Za-z0-9_-]+$ ]] || fail "'api_key' does not look like a SupaBird API key."

  response="$(mktemp)" || fail "could not make a temporary file."
  headers="$(mktemp)" || fail "could not make a temporary file."
  trap 'rm -f "$response" "$headers"' EXIT

  local status job state id when
  request POST "$path" "$body" ||
    fail "the request did not finish. Check SupaBird before you run it again, to avoid a duplicate."

  case "$status" in
    200 | 201) ;;
    202)
      job="$(field .job_id)"
      [[ "$job" =~ ^[A-Za-z0-9_-]+$ ]] || fail "SupaBird answered 202 without a job id."
      state="running"
      for _ in $(seq 1 30); do
        sleep "${SUPABIRD_POLL_SECONDS:-3}"
        request GET "/v1/jobs/$job" || continue
        [ "$status" = "200" ] || api_error "$status"
        state="$(field .status)"
        [ "$state" = "running" ] || break
      done
      [ "$state" != "failed" ] || fail "scheduling failed: $(field '.error | if type == "object" then .message else . end')"
      if [ "$state" != "completed" ]; then
        say "SupaBird is still working on it (job $job). Check SupaBird before you run it again."
        return 0
      fi
      ;;
    *) api_error "$status" ;;
  esac

  id="$(field '.id // .result.id')"
  if [ "$path" = "/v1/drafts" ]; then
    say "Saved a draft in SupaBird (id ${id:-unknown}). Nothing was published."
  else
    when="$(field '.scheduled_at // .result.scheduled_at')"
    say "Scheduled in SupaBird (id ${id:-unknown}${when:+, at $when})."
  fi
  local warnings
  warnings="$(jq -r '(.warnings // .result.warnings // [])[] | "Warning, \(.network): \(.message)"' "$response" 2>/dev/null || true)"
  [ -z "$warnings" ] || say "$warnings"
}

# A SupaBird problem doesn't fail the pipeline unless fail_on_error is on. A misspelt value does.
strict=false
boolean fail_on_error "${PLUGIN_FAIL_ON_ERROR:-}" && strict=true
(main)
code=$?
if [ "$code" -ne 0 ]; then
  [ "$strict" = "false" ] || exit "$code"
  say "SupaBird: nothing is confirmed as saved. The pipeline goes on (set fail_on_error: true to stop it)." >&2
fi
exit 0
