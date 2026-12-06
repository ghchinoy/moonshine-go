#!/usr/bin/env bash
# Checks for upstream drift between moonshine-go's pinned MOONSHINE_RELEASE_TAG
# and upstream moonshine-ai/moonshine releases, tags, active dev-v* branches,
# C API headers, CDN assets, and open PRs/issues.
#
# Usage:
#   scripts/check-upstream.sh [target_ref]
#
# If target_ref is omitted, checks the latest upstream release tag AND (if
# ahead) the active dev-v* branch so unreleased work is never hidden when
# MOONSHINE_RELEASE_TAG already matches the latest tag.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

UPSTREAM_REPO="moonshine-ai/moonshine"
PINNED_TAG_FILE="${REPO_ROOT}/MOONSHINE_RELEASE_TAG"

if [[ ! -f "${PINNED_TAG_FILE}" ]]; then
  echo "error: ${PINNED_TAG_FILE} not found" >&2
  exit 1
fi

PINNED_TAG="$(tr -d '[:space:]' < "${PINNED_TAG_FILE}")"
TARGET_REF="${1:-}"

echo "=================================================================="
echo " Upstream Synchronization & Drift Inspector"
echo " Pinned Release Tag:  ${PINNED_TAG}"
echo " Upstream Repository: https://github.com/${UPSTREAM_REPO}"
echo "=================================================================="
echo ""

# Check prerequisites
if ! command -v gh >/dev/null 2>&1; then
  echo "warning: GitHub CLI ('gh') not found. Using git remote inspection."
  USE_GH=0
else
  USE_GH=1
fi

compare_ref() {
  local base_ref="$1"
  local head_ref="$2"
  local label="$3"

  echo "==> Comparing ${base_ref}...${head_ref} (${label})..."
  if [[ "${USE_GH}" -ne 1 ]]; then
    echo "  (install 'gh' to inspect commits and C API header diffs)"
    echo ""
    return
  fi

  local compare_data
  compare_data="$(gh api "repos/${UPSTREAM_REPO}/compare/${base_ref}...${head_ref}" 2>/dev/null || true)"
  if [[ -z "${compare_data}" ]] || ! echo "${compare_data}" | jq -e '.ahead_by != null' >/dev/null 2>&1; then
    echo "  (Could not fetch commit comparison via GitHub API)"
    echo ""
    return
  fi

  local ahead_by behind_by
  ahead_by="$(echo "${compare_data}" | jq -r .ahead_by)"
  behind_by="$(echo "${compare_data}" | jq -r .behind_by)"
  echo "  Ahead by: ${ahead_by} commits, Behind by: ${behind_by} commits"

  if [[ "${ahead_by}" -eq 0 ]]; then
    echo "  ✓ No new commits."
    echo ""
    return
  fi

  echo ""
  echo "  Recent upstream commits:"
  echo "${compare_data}" | jq -r '.commits[-10:][] | "    • " + (.sha[0:8]) + " (" + (.commit.author.date[0:10]) + ") " + ((.commit.message | split("\n"))[0])'
  echo ""

  local c_api_touched
  c_api_touched="$(echo "${compare_data}" | jq -r '.files[] | select(.filename == "core/moonshine-c-api.h") | .filename')"
  if [[ -n "${c_api_touched}" ]]; then
    echo "  ⚠️  ALERT: core/moonshine-c-api.h HAS CHANGED between ${base_ref} and ${head_ref}!"
    echo "      Inspect header diff and verify pkg/moonshine bindings & MOONSHINE_HEADER_VERSION."
  else
    echo "  ✓ core/moonshine-c-api.h has NOT changed (C ABI and HEADER_VERSION remain compatible)."
  fi

  local catalog_touched
  catalog_touched="$(echo "${compare_data}" | jq -r '.files[] | select(.filename == "core/moonshine-model-catalog.cpp") | .filename')"
  if [[ -n "${catalog_touched}" ]]; then
    echo "  ℹ️  NOTE: core/moonshine-model-catalog.cpp changed (check for new model pins, languages, or TTS voices)."
  fi

  local core_files
  core_files="$(echo "${compare_data}" | jq -r '.files[] | select(.filename | startswith("core/")) | .filename')"
  if [[ -n "${core_files}" ]]; then
    echo ""
    echo "  Upstream core/ files modified:"
    echo "${core_files}" | sed 's/^/    • /'
  fi
  echo ""
}

# 1. Discover latest tags and branches
echo "==> Querying upstream refs..."
REMOTE_TAGS="$(git ls-remote --tags "https://github.com/${UPSTREAM_REPO}.git" | grep -v '\^{}' | awk '{print $2}' | sed 's@refs/tags/@@' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+' || true)"
LATEST_TAG="$(echo "${REMOTE_TAGS}" | sort -V | tail -n 1)"

DEV_BRANCH="$(git ls-remote --heads "https://github.com/${UPSTREAM_REPO}.git" | awk '{print $2}' | sed 's@refs/heads/@@' | grep -E '^dev-v' | sort -V | tail -n 1 || true)"
if [[ -z "${DEV_BRANCH}" ]]; then
  DEV_BRANCH="main"
fi

COMPARE_REF="${TARGET_REF:-${LATEST_TAG}}"
if [[ -z "${COMPARE_REF}" ]]; then
  COMPARE_REF="${DEV_BRANCH}"
fi

echo "  Pinned tag:         ${PINNED_TAG}"
echo "  Latest remote tag:  ${LATEST_TAG:-none}"
echo "  Active dev branch:  ${DEV_BRANCH}"
echo "  Primary target:     ${COMPARE_REF}"
echo ""

# 2. Check if pinned tag matches latest
if [[ "${PINNED_TAG}" == "${LATEST_TAG}" ]]; then
  echo "✓ Pinned tag matches latest upstream release tag (${PINNED_TAG})."
else
  echo "! Pinned tag (${PINNED_TAG}) differs from latest upstream tag (${LATEST_TAG})."
fi
echo ""

# 3. Check GitHub Release & Prebuilt Assets for COMPARE_REF
echo "==> Checking release publication and prebuilt assets for ${COMPARE_REF}..."
if [[ "${USE_GH}" -eq 1 ]]; then
  REL_JSON="$(gh api "repos/${UPSTREAM_REPO}/releases/tags/${COMPARE_REF}" 2>/dev/null || true)"
  if echo "${REL_JSON}" | jq -e '.id != null' >/dev/null 2>&1; then
    DRAFT="$(echo "${REL_JSON}" | jq -r .draft)"
    PRERELEASE="$(echo "${REL_JSON}" | jq -r .prerelease)"
    PUB_AT="$(echo "${REL_JSON}" | jq -r .published_at)"
    ASSET_COUNT="$(echo "${REL_JSON}" | jq -r '.assets | length')"
    echo "✓ GitHub Release exists for ${COMPARE_REF} (published: ${PUB_AT}, assets: ${ASSET_COUNT}, draft: ${DRAFT}, prerelease: ${PRERELEASE})"
    echo "  Platforms checked:"
    for p in linux-x86_64 linux-arm64 macos-arm64; do
      if echo "${REL_JSON}" | jq -e --arg name "moonshine-voice-${p}.tar.gz" '.assets[] | select(.name == $name)' >/dev/null 2>&1; then
        echo "    ✓ ${p}: asset present"
      else
        echo "    ✗ ${p}: asset missing"
      fi
    done
  else
    echo "✗ No published GitHub Release found for ${COMPARE_REF} (HTTP 404 / tag exists but release/assets not published)."
    echo "  Note: Do NOT bump MOONSHINE_RELEASE_TAG until release assets are uploaded!"
  fi
else
  echo "(install 'gh' to automatically verify release asset payloads)"
fi
echo ""

# 4. Compare commits & inspect C API header diff
if [[ "${PINNED_TAG}" != "${COMPARE_REF}" ]]; then
  compare_ref "${PINNED_TAG}" "${COMPARE_REF}" "primary target"
fi

# When no explicit TARGET_REF was given, also preview the active dev-v* branch
if [[ -z "${TARGET_REF}" && "${DEV_BRANCH}" != "${COMPARE_REF}" ]]; then
  compare_ref "${PINNED_TAG}" "${DEV_BRANCH}" "upcoming dev branch"
fi

# 5. Surface open PRs targeting DEV_BRANCH and recent issues
if [[ "${USE_GH}" -eq 1 ]]; then
  echo "==> Open upstream PRs targeting ${DEV_BRANCH}:"
  OPEN_PRS="$(gh api "repos/${UPSTREAM_REPO}/pulls?state=open&base=${DEV_BRANCH}&per_page=10" --jq '.[] | "    • #" + (.number|tostring) + " " + .title + " (updated " + .updated_at[0:10] + ")"' 2>/dev/null || true)"
  if [[ -n "${OPEN_PRS}" ]]; then
    echo "${OPEN_PRS}"
  else
    echo "    (none)"
  fi
  echo ""
fi

# 6. Check local clone if present
LOCAL_SRC="${MOONSHINE_SRC:-${HOME}/projects/github/moonshine}"
if [[ -d "${LOCAL_SRC}/.git" ]]; then
  echo "==> Local Moonshine clone detected at ${LOCAL_SRC}:"
  CURRENT_BRANCH="$(git -C "${LOCAL_SRC}" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "detached")"
  CURRENT_COMMIT="$(git -C "${LOCAL_SRC}" rev-parse --short HEAD 2>/dev/null || echo "unknown")"
  echo "  Current branch: ${CURRENT_BRANCH} (${CURRENT_COMMIT})"
  DIRTY="$(git -C "${LOCAL_SRC}" status --porcelain 2>/dev/null || true)"
  if [[ -n "${DIRTY}" ]]; then
    echo "  Local worktree has uncommitted modifications."
  else
    echo "  Local worktree is clean."
  fi
else
  echo "(Local moonshine source checkout not found at ${LOCAL_SRC}; export MOONSHINE_SRC to point to one)"
fi

echo ""
echo "=================================================================="
echo " Upstream Synchronization Check Completed"
echo "=================================================================="
