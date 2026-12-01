# Working on this repository

## Git and pull requests
- Commit, push to `claude/*` branches and open pull requests without asking.
- **Never merge a pull request, enable auto-merge, or push to `main` unless the user explicitly says "merge" for that PR in the current conversation.** Opening a PR is the end of the task until then; say the PR is ready and wait.
- `.claude/settings.json` enforces this: merges and pushes to `main` always ask for confirmation.

## Checks before a PR
- `node --test tests/web.test.js` must pass.
- Changed files under `web/` need a new `?v=` cache version in `web/index.html` (the test checks it).
