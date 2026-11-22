<#
.SYNOPSIS
    The repo's own checks (tests, type checks), run before a push. Put them here: the kit cannot know them.

.DESCRIPTION
    Like post-worktree-create.ps1, this is a hook the repo supplies. It is only needed when orchestration-config.json
    'mode' is FULL_AUTO_LOCAL, where the worker prompt tells the worker to run it before merging. When you write it:
      - run every check the repo wants run, however the repo defines them;
      - print one result line per check and a total;
      - exit 0 when every check passed and 1 when any failed.
    Until you do, it fails with the message below.
#>
throw 'pre-push-check.ps1 is a stub: put this repo''s checks in .orchestration/pre-push-check.ps1.'
