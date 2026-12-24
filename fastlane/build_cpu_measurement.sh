#!/bin/bash
set -euo pipefail

base_revision=${1:?Pass the base revision}
device=${2:?Pass a simulator UDID}
build_dir=${3:?Pass a new absolute build directory}
sdk=$(pwd -P)
prefix=$(git rev-parse --show-prefix)
mkdir "$build_dir"
git worktree add --detach "$build_dir/base" "$base_revision"
cleanup() {
    cd "$sdk"
    if [[ -d "$build_dir/candidate" ]]; then git worktree remove --force "$build_dir/candidate"; fi
    git worktree remove --force "$build_dir/base"
}
trap cleanup EXIT
git worktree add --detach "$build_dir/candidate" HEAD
candidate_sdk="$build_dir/candidate/$prefix"
git diff --binary HEAD -- . | git -C "$build_dir/candidate" apply --allow-empty
git ls-files --others --exclude-standard -z -- . | rsync -a --from0 --files-from=- "$sdk/" "$candidate_sdk/"

export TUIST_INCLUDE_TEST_DEPENDENCIES=false TUIST_RC_XCODE_PROJECT=true TUIST_RC_REMOTE=false
for variant in base candidate; do
    cd "$build_dir/$variant/$prefix"
    cp "$sdk/Local.xcconfig" Local.xcconfig
    # SwiftPM checks out every pin in Package.resolved, even those the manifest doesn't declare.
    rm -f Tuist/Package.resolved
    tuist install
    tuist generate AutomatedSDKTestsApp --no-open
    xcodebuild -quiet build -workspace RevenueCat-Tuist.xcworkspace -scheme AutomatedSDKTestsApp \
        -configuration Release -destination "platform=iOS Simulator,id=$device" \
        -derivedDataPath "$build_dir/$variant-derived" ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO \
        ENABLE_TESTABILITY=YES SWIFT_OPTIMIZATION_LEVEL=-O 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG RC_CPU_MEASUREMENT'
done
