#!/bin/bash
set -euo pipefail

# Deploys a standalone package under AdapterSDKs/ to its own SPM repo.
# Rewrites the local path dependency to a versioned dependency, then commits, tags, and pushes.
#
# Usage:
#   ci_scripts/deploy-adapter-spm.sh <adapter> <target-repo> <version>              # commits, tags, and pushes
#   ci_scripts/deploy-adapter-spm.sh <adapter> <target-repo> <version> --dry-run    # preview changes without pushing
#
# Example:
#   ci_scripts/deploy-adapter-spm.sh RevenueCatAdMob purchases-ios-admob 5.0.0 --dry-run

USAGE="Usage: deploy-adapter-spm.sh <adapter> <target-repo> <version> [--dry-run]"
ADAPTER="${1:?${USAGE}}"
TARGET_REPO="${2:?${USAGE}}"
VERSION="${3:?${USAGE}}"
DRY_RUN="${4:-}"

case "${ADAPTER}:${TARGET_REPO}" in
    RevenueCatAdMob:purchases-ios-admob | RevenueCatAds:purchases-ios-ads) ;;
    *)
        echo "Unsupported adapter/target-repo: ${ADAPTER}/${TARGET_REPO}" >&2
        echo "Supported: RevenueCatAdMob/purchases-ios-admob, RevenueCatAds/purchases-ios-ads" >&2
        exit 1
        ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ADAPTER_DIR="${REPO_ROOT}/AdapterSDKs/${ADAPTER}"
if [ ! -f "${ADAPTER_DIR}/Package.swift" ]; then
    echo "No Package.swift found in ${ADAPTER_DIR}" >&2
    exit 1
fi

WORK_DIR="$(mktemp -d)"
if [ "${DRY_RUN}" != "--dry-run" ]; then
    trap 'rm -rf "${WORK_DIR}"' EXIT
fi

# Clone the target repo
git clone "git@github.com:RevenueCat/${TARGET_REPO}.git" "${WORK_DIR}"
cd "${WORK_DIR}"

# Clear existing contents (except .git)
git rm -rf . 2>/dev/null || true

# Copy adapter sources
cp -a "${ADAPTER_DIR}/." .
rm -f Package.resolved

# Rewrite Package.swift: replace local path dep with versioned dep
# sed -i behaves differently on macOS (requires '') vs Linux (no argument)
if [[ "$(uname)" == "Darwin" ]]; then
    sed -i '' 's|.package(name: "purchases-ios", path: "../..")|.package(url: "https://github.com/RevenueCat/purchases-ios-spm.git", exact: "'"${VERSION}"'")|' Package.swift
    sed -i '' 's|package: "purchases-ios"|package: "purchases-ios-spm"|' Package.swift
else
    sed -i 's|.package(name: "purchases-ios", path: "../..")|.package(url: "https://github.com/RevenueCat/purchases-ios-spm.git", exact: "'"${VERSION}"'")|' Package.swift
    sed -i 's|package: "purchases-ios"|package: "purchases-ios-spm"|' Package.swift
fi

if [ "${DRY_RUN}" = "--dry-run" ]; then
    echo "=== Dry run: showing rewritten Package.swift ==="
    cat Package.swift
    echo ""
    echo "=== Files that would be committed ==="
    git add -A
    git status
    echo "=== Dry run complete — remove --dry-run to push ==="
    echo "=== Work dir kept at: ${WORK_DIR} ==="
else
    git add -A
    git commit -m "Release ${VERSION}"
    git tag "${VERSION}"
    git push origin main
    git push origin "${VERSION}"
fi
