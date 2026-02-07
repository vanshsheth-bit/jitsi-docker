#!/usr/bin/env bash
set -euo pipefail

RECORDINGS_DIR="${1:-}"

if [[ -z "${RECORDINGS_DIR}" ]]; then
  echo "[finalize] RECORDINGS_DIR arg missing" >&2
  exit 1
fi

WEBHOOK_URL="${RECORDING_WEBHOOK_URL:-}"
WEBHOOK_SECRET="${RECORDING_WEBHOOK_SECRET:-}"

if [[ -z "${WEBHOOK_URL}" || -z "${WEBHOOK_SECRET}" ]]; then
  echo "[finalize] RECORDING_WEBHOOK_URL/RECORDING_WEBHOOK_SECRET not set" >&2
  exit 1
fi

# Find the mp4 artifact (prefer the newest)
MP4_PATH=$(ls -1t "${RECORDINGS_DIR%/}"/*.mp4 2>/dev/null | head -n 1 || true)
if [[ -z "${MP4_PATH}" ]]; then
  echo "[finalize] no mp4 found in ${RECORDINGS_DIR}" >&2
  exit 1
fi

# Resolve meeting code
MEETING_CODE=""

# Try metadata.json if available
METADATA_FILE="${RECORDINGS_DIR%/}/metadata.json"
if [[ -f "${METADATA_FILE}" ]]; then
  MEETING_URL=$(python3 - "${METADATA_FILE}" <<'PY'
import json
import sys
p = sys.argv[1]
with open(p, 'r', encoding='utf-8') as f:
    m = json.load(f)
print(m.get('meeting_url',''))
PY
  )

  if [[ -n "${MEETING_URL}" ]]; then
    MEETING_CODE=$(python3 - "${MEETING_URL}" <<'PY'
import sys
from urllib.parse import urlparse
u = sys.argv[1]
path = urlparse(u).path.strip('/')
print(path.split('/')[-1] if path else '')
PY
    )
  fi
fi

# Fallback: parse from mp4 filename (prefix before first underscore)
if [[ -z "${MEETING_CODE}" ]]; then
  base_name=$(basename "${MP4_PATH}")
  MEETING_CODE="${base_name%%_*}"
fi

if [[ -z "${MEETING_CODE}" ]]; then
  echo "[finalize] could not determine meeting_code" >&2
  exit 1
fi

TS=$(date -u +"%Y%m%dT%H%M%SZ")
OUT_DIR="/backend-recordings/${MEETING_CODE}"
mkdir -p "${OUT_DIR}"
OUT_FILE="${TS}.mp4"

# Copy (not move) to keep Jibri directory intact
cp -f "${MP4_PATH}" "${OUT_DIR}/${OUT_FILE}"

REL_PATH="${MEETING_CODE}/${OUT_FILE}"

# Notify backend
curl -sS -X POST "${WEBHOOK_URL}" \
  -H "Content-Type: application/json" \
  -H "X-Recording-Secret: ${WEBHOOK_SECRET}" \
  -d "{\"meeting_code\":\"${MEETING_CODE}\",\"recording_url\":\"${REL_PATH}\"}" \
  >/tmp/jibri_finalize_webhook.out

echo "[finalize] stored ${REL_PATH} and called webhook"
