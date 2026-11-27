#!/usr/bin/env bash
# The repo's own checks (tests, type checks), run before a push. Put them here: orclite cannot know them.
#
# Like post-worktree-create.sh, this is a hook the repo supplies. It is only needed when config.json
# 'workflowMode' is FULL_AUTO_LOCAL, where the worker prompt tells the worker to run it before merging. When you write it:
#   - run every check the repo wants run, however the repo defines them;
#   - print one result line per check and a total;
#   - exit 0 when every check passed and 1 when any failed.
# Until you do, it fails with the message below.
echo "pre-push-check.sh is a stub: put this repo's checks in .orclite/hooks/pre-push-check.sh." >&2
exit 1
