# Contributing

- **Run the tests:** `pwsh test/run-tests.ps1` (needs `pwsh` 7.3+, `git`, the `backlog` CLI and Pester 5; `pwsh eng/dev-install.ps1` installs Pester). Add `-Flavor both` to run the sh scripts too (in WSL on Windows).
- **Line endings:** every text file uses LF, whatever `core.autocrlf` says (`.gitattributes` enforces it; `pwsh eng/release/validate-line-endings.ps1` checks it).
- **Both flavors change together:** every script has a ps1 and an sh version that behave the same. A change to one needs the matching change to the other, and the same tests run against both.

## About the Tests

`pwsh test/run-tests.ps1 -Flavor ps1|sh|both` runs the Pester suite against fake agents (the sh flavor runs in WSL). `test/integration/` has scripts that run a real agent in a scratch repo and use tokens, so they are run on purpose: `smoke-single-repo.ps1` and `smoke-multi-repo.ps1` (each takes `-Root <scratch folder>`, and `-Keep` to leave the run behind; they copy your Claude login into a scratch Claude config and never change your own), and `setup-prompt-with-real-claude.ps1` for the setup prompt in the README.
