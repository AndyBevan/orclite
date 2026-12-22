# Configuration

How to configure orclite in your repo, what the worker is told, and how to build cards in other repos. Install first: see [INSTALL.md](../INSTALL.md).

## config.json

Your repo's settings live in `.orclite/config.json`:

| Key | Meaning |
|---|---|
| `tasksDir` | Where the card files are (`backlog/tasks`). |
| `mainBranch` | The branch `done` and `clean` check a worker's branch is merged into, and that `FULL_AUTO_LOCAL` workers merge to (default `main`). |
| `conventionsFile` | The file the worker is told to read and follow, `AGENTS.md` or `CLAUDE.md`. |
| `agent` | `claude` (default) or `codex`. |
| `defaultWorkerModel` | Claude only. The model for a worker whose card has no `model-<name>` label. |
| `workflowMode` | `MINIMAL` (report back only), `FULL_AUTO_LOCAL` (also run checks, merge and push) or `NOREPORT`. |
| `worktree.baseDir` | Where worktrees go, e.g. `../{repo}.worktrees`. |
| `worktree.branchPrefix` | Prefix for a worker's branch name, e.g. `worktree-`. |
| `protectedBranches` | Branch name patterns `wrangle-clean-remote` never deletes. |
| `worktree.manager` | What makes the worktrees: `git-scripts` (default, plain git with orclite's scripts) or `worktrunk` (the Worktrunk tool, with its hook in `.config/wt.toml`). |
| `enableMultiRepo` | `false` (default). When `true`, a card can name another repo to build in (see Multiple repos below); needs `repos.root`. |
| `repos.root` | With `enableMultiRepo`: the folder holding `repos/` (the clones) and `workspaces/` (the worktrees), e.g. `~/orclite`. |
| `repos.catalog` | Optional. The catalog file in `.orclite/`, default `repos.json`. |

## The Worker's Prompt

The prompt a worker is given is put together from files in the skill's `kickoff/` folder, one per choice:

1. `KICKOFF.md`: the task, the same for every worker.
2. `KICKOFF_CARD_LOCAL.md` or `KICKOFF_CARD_MULTI_REPO.md`: where the card lives and how the worker updates it (the second is used when the card builds in another repo).
3. `KICKOFF_WORKFLOW_<workflowMode>.md`: how far the worker goes and how it reports, from `workflowMode`.
4. `.orclite/KICKOFF_CUSTOM.md`, if you add one: your own text, added at the end.

So `enableMultiRepo` and `workflowMode` can be set independently.

## Multiple Repos

By default a card and the code it changes are in the same repo. With multiple repos, your cards live in one repo (the orchestrator repo, where orclite is installed) and each card says which other repo its worker should build in, so one backlog can drive work across many repos.

- A card names its repo, and it is one repo per card. If work needs two repos, make two cards with a dependency.
- The worker builds in a worktree of that repo, in `<root>/workspaces/<repo>/<card>`. `worktree.baseDir` does not apply there; `worktree.branchPrefix` does.
- The worker updates its card in the orchestrator checkout and commits it there. It never pushes.
- `done` and `clean` check that the card is Done in the orchestrator and that the branch is merged in the card's repo.
- `wrangle-clean-remote` only works on the orchestrator repo.
- If `enableMultiRepo` is `false`, a `repo:` label is ignored.

### Setting It Up

1. In `.orclite/config.json` set `"enableMultiRepo": true` and `"repos": { "root": "~/orclite" }`.
2. Optional - (if you want the orclite workspace create / pre-push-check hooks): run `setup-repo` once in each repo the cards will build in (`-Target <repo>`), and commit what it creates there.
3. Give each card that builds elsewhere a `repo:` label (`card-new --repo web-app-2`, or `backlog task edit CARD-<N> -l repo:web-app-2`):
   - `repo:web-app-2` is looked up in `.orclite/repos.json`, and the card fails to start if it is not there.
   - `repo:AndyBevan/web-app` uses the existing clone at `<root>/repos/web-app` (clone it there yourself first; orclite does not clone).
   - No `repo:` label means the orchestrator repo itself, as without the flag.

`.orclite/repos.json`:

```json
{
  "repos": {
    "web-app-2": { "path": "~/code/web-app-2", "mainBranch": "main" },
    "product-a": {}
  }
}
```

`path` defaults to `<root>/repos/<name>`. `mainBranch` and `conventionsFile` (the file the worker is told to follow) default to the ones in `config.json`, and can be set per repo here.
