#!/bin/bash
# Обновить Casks/flowlocal.rb под последний (или указанный) релиз на GitHub:
# версия - из тега, sha256 - из дайджеста файла, который считает сам GitHub.
#
#   mac/tools/bump-cask.sh          последний релиз
#   mac/tools/bump-cask.sh v3.5     конкретный
set -euo pipefail
cd "$(dirname "$0")/../.."
REPO=kandoapps/flowlocal
TAG="${1:-$(gh api "repos/$REPO/releases/latest" -q .tag_name)}"
VERSION="${TAG#v}"
DIGEST="$(gh api "repos/$REPO/releases/tags/$TAG" -q ".assets[] | select(.name == \"FlowLocal-$VERSION.dmg\") | .digest")"
SHA="${DIGEST#sha256:}"
[ -n "$SHA" ] || { echo "в релизе $TAG нет FlowLocal-$VERSION.dmg" >&2; exit 1; }
sed -i '' -E "s/^  version \".*\"/  version \"$VERSION\"/; s/^  sha256 \".*\"/  sha256 \"$SHA\"/" Casks/flowlocal.rb
echo "Casks/flowlocal.rb: $VERSION $SHA"
