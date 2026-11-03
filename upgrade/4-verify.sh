#!/bin/bash
# Step 6 (after the kernel build, steps 4-5) - verify everything. Kept for compatibility: the full check lives in tools/mbp115-check.
#   bash upgrade/4-verify.sh [--sleep] [--interactive]
exec bash "$(cd "$(dirname "$0")/.." && pwd)/tools/mbp115-check" "$@"
