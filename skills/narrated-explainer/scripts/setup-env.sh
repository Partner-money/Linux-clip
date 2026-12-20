#!/usr/bin/env bash
# The narrated-explainer skill lives in this repo, so its environment is the repo's:
# delegate to scripts/setup-env.sh (prefixes everything with LINUX_CLIP_ROOT).
#   source skills/narrated-explainer/scripts/setup-env.sh
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/../../../scripts/setup-env.sh"
