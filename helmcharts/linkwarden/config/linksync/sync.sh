#!/bin/sh
set -eu

apk add --no-cache curl jq >/dev/null

MINIFLUX_URL="${MINIFLUX_URL:-http://miniflux.default.svc.cluster.local}"
LINKWARDEN_URL="${LINKWARDEN_URL:-http://linkwarden.default.svc.cluster.local}"
STATE_FILE="${STATE_FILE:-/state/processed.json}"
DELAY="${SYNC_DELAY_SECONDS:-1}"

mkdir -p "$(dirname "$STATE_FILE")"

if [ ! -s "$STATE_FILE" ]; then
  printf '[]\n' > "$STATE_FILE"
fi

if ! jq -e 'type == "array"' "$STATE_FILE" >/dev/null 2>&1; then
  echo "invalid state file: $STATE_FILE" >&2
  exit 1
fi

mark_processed() {
  jq --argjson id "$1" '. + [$id] | unique' "$STATE_FILE" > "${STATE_FILE}.tmp"
  mv "${STATE_FILE}.tmp" "$STATE_FILE"
}

STARRED=$(curl -sS -f --max-time 30 -H "X-Auth-Token: ${MINIFLUX_API_TOKEN}" \
  "${MINIFLUX_URL}/v1/entries/ids?starred=true&limit=10000" | jq -c '.entry_ids')

PROCESSED=$(cat "$STATE_FILE")
NEW_IDS=$(jq -nr --argjson starred "$STARRED" --argjson processed "$PROCESSED" \
  '$starred - $processed | sort | .[]')

if [ -z "$NEW_IDS" ]; then
  echo "no new starred entries"
  exit 0
fi

count=0
for id in $NEW_IDS; do
  entry=$(curl -sS -f --max-time 30 -H "X-Auth-Token: ${MINIFLUX_API_TOKEN}" \
    "${MINIFLUX_URL}/v1/entries/${id}")

  url=$(printf '%s' "$entry" | jq -r '.url // empty')
  title=$(printf '%s' "$entry" | jq -r '.title // empty')

  if [ -z "$url" ]; then
    echo "miniflux entry ${id} has no url; skipping"
    mark_processed "$id"
    continue
  fi

  payload=$(jq -n \
    --arg url "$url" \
    --arg name "$title" \
    --arg collection_id "${LINKWARDEN_COLLECTION_ID:-}" \
    --arg tag "${LINKWARDEN_TAG:-}" '
    {url: $url, name: $name}
    + (if $collection_id != "" then {collection: {id: ($collection_id | tonumber)}} else {} end)
    + (if $tag != "" then {tags: [{name: $tag}]} else {} end)
  ')

  attempt=0
  while :; do
    attempt=$((attempt + 1))
    status=$(curl -sS -o /tmp/linkwarden-response -w '%{http_code}' --max-time 30 \
      -X POST "${LINKWARDEN_URL}/api/v1/links" \
      -H "Authorization: Bearer ${LINKWARDEN_API_TOKEN}" \
      -H "Content-Type: application/json" \
      --data "$payload" || true)

    case "$status" in
      2??)
        echo "synced miniflux entry ${id} to linkwarden (${status})"
        break
        ;;
      409)
        echo "miniflux entry ${id} already exists in linkwarden (409)"
        break
        ;;
      429)
        if [ "$attempt" -ge 5 ]; then
          echo "rate limited syncing miniflux entry ${id}" >&2
          exit 1
        fi
        wait_time=$((attempt * 5))
        echo "rate limited syncing miniflux entry ${id}; retrying in ${wait_time}s"
        sleep "$wait_time"
        ;;
      *)
        if [ "$attempt" -ge 3 ]; then
          echo "failed syncing miniflux entry ${id} to linkwarden (status ${status})" >&2
          cat /tmp/linkwarden-response >&2 2>/dev/null || true
          exit 1
        fi
        wait_time=$((attempt * 2))
        echo "failed syncing miniflux entry ${id} (status ${status}); retrying in ${wait_time}s"
        sleep "$wait_time"
        ;;
    esac
  done

  mark_processed "$id"
  count=$((count + 1))
  sleep "$DELAY"
done

echo "synced ${count} starred entries"
