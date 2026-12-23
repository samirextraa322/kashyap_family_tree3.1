#!/usr/bin/env bash
# Vercel "ignored build step": exit 0 skips the build, exit 1 builds.
# Skips only when nothing the admin site uses changed since its last deployment; builds whenever unsure.
cd "$(git rev-parse --show-toplevel)" || exit 1
base="${VERCEL_GIT_PREVIOUS_SHA:-}"
[ -n "$base" ] || exit 1
git cat-file -e "$base^{commit}" 2>/dev/null || git fetch --quiet --depth=200 origin "$base" 2>/dev/null || exit 1
git diff --quiet "$base" HEAD -- apps/admin packages package.json pnpm-lock.yaml pnpm-workspace.yaml scripts/vercel-skip-unchanged-admin.sh || exit 1
exit 0
