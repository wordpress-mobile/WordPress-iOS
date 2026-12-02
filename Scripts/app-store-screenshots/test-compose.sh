#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/../.." && pwd)"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT

# compose.swift is a script: drop its top-level entry point so the tests can be compiled with its types.
sed '/^\/\/ MARK: - Main$/,$d' "$script_dir/compose.swift" > "$build_dir/Compositor.swift"
cp "$script_dir/compose-tests.swift" "$build_dir/main.swift"

xcrun swiftc -o "$build_dir/compose-tests" "$build_dir/Compositor.swift" "$build_dir/main.swift"
"$build_dir/compose-tests" "$repo_root/fastlane/appstoreres/jetpack_metadata"
