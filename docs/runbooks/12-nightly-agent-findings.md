# 12: Nightly agent findings on a Project board

Turns on a nightly Claude Code run that looks at one area of the repo, files at most three improvement points as GitHub issues labelled `agent-finding`, and has a GitHub Project put them in an Inbox for you to triage in the morning. Everything runs from your workstation and in a browser; nothing touches the cluster. Do [runbook 09](09-ci.md) first: this reuses its `CLAUDE_CODE_OAUTH_TOKEN` secret (step 2), its ruleset and its pull request flow (step 7).

Why: [ADR-0016](../decisions/0016-nightly-agent-findings.md) (issues on a board, safety rules, duplicates), building on [ADR-0008](../decisions/0008-agents-in-ci.md).

Versions: Claude Code is pinned in the workflow, with the same version as the PR review, and Renovate keeps both up to date; see `CLAUDE_CODE_VERSION` in the workflow for the current one. gh **2.106.1** on the workstation. The workflow is `.github/workflows/agent-findings.yml`, its prompt `.github/agent-findings-prompt.md`, the answer's shape `.github/agent-findings.schema.json`.

It runs every night at 02:17 UTC, with one focus a weekday: Monday `runbooks`, Tuesday `drift`, Wednesday `plan`, Thursday `tooling`, Friday `decisions`, Saturday `manifests`, Sunday `docs`. Each run counts against the Pro plan's limits, which are shared with your interactive use.

## 1. Create the label

The workflow files issues with this label, and the Project picks them up by it. `gh issue create` fails if the label doesn't exist.

```bash
# on workstation, from the repo root
gh label create agent-finding --color 5319E7 --description "Filed by the nightly agent-findings workflow (ADR-0016)"
```

**Verify:**

```bash
# on workstation, from the repo root
gh label list --search agent-finding
```

It lists `agent-finding`.

## 2. Create the Project and link it to the repo

`gh` needs the `project` scope for this. The refresh opens the browser once.

```bash
# on workstation, from the repo root
gh auth refresh -s project
gh project create --owner "@me" --title "Homelab" --format json --jq .number
```

It prints the Project's number. Set it for the next commands (`NUMBER` is a placeholder: replace it with that number). Later steps set it again, because you may run them in another shell; `gh project list --owner "@me"` shows it any time.

```bash
# on workstation, from the repo root
project=NUMBER
gh project link "$project" --owner "@me"
```

New Projects are private, which is fine: the issues are public anyway, and the board is only for you.

**Verify:**

```bash
# on workstation, from the repo root
gh project view "$project" --owner "@me"
```

It shows the title `Homelab`, and the repo appears under the Project's linked repositories (`gh project view "$project" --owner "@me" --web`, then **Settings**, or the repo's **Projects** tab).

## 3. Set up the board in the browser

The built-in workflows can only be set in the web UI.

```bash
# on workstation, from the repo root
project=NUMBER                        # the number of the Project: gh project list --owner "@me"
gh project view "$project" --owner "@me" --web
```

1. **Status values.** Open the Status field's settings (a column's **⋯** menu, or **⋯ > Settings > Status**). Rename `Todo` to `Inbox`, add `Accepted` after it, and keep `In Progress` and `Done`.
2. **Board view.** If the view is a table, switch it to **Board**, grouped by Status.
3. **Workflows** (**⋯ > Workflows**):
   - **Auto-add to project:** turn it on with repository *this repo* and filter `is:issue label:agent-finding`. This is what gets the issues onto the board: the workflow's own token can't write to a Project you own, so no token is needed for this part.
   - **Item added to project:** set Status to `Inbox`.
   - **Item closed:** set Status to `Done` (on by default).
   - **Pull request merged:** set Status to `Done` (on by default).

**Verify:** the board shows four columns (Inbox, Accepted, In Progress, Done), and the Workflows page lists Auto-add as **On** with the filter above.

## 4. Merge the workflow

The workflow, its prompt and its schema reach `main` through a pull request, like every change ([runbook 09](09-ci.md) step 7). `schedule` and `workflow_dispatch` only run workflows that are on the default branch, so nothing runs before the merge.

**Verify:**

```bash
# on workstation, from the repo root
gh workflow list
```

`agent-findings` is listed as `active`.

## 5. Run it once by hand

Pick a focus, or leave out `-f focus=...` for the weekday's one.

```bash
# on workstation, from the repo root
gh workflow run agent-findings.yml -f focus=runbooks
sleep 10
run=$(gh run list --workflow agent-findings.yml --limit 1 --json databaseId --jq '.[0].databaseId')
gh run watch "$run"
```

**Verify:**

```bash
# on workstation, from the repo root
project=NUMBER                        # the number of the Project: gh project list --owner "@me"
gh run view "$run"
gh issue list --label agent-finding
gh project item-list "$project" --owner "@me"
```

- The three jobs `known`, `analyse` and `file` passed.
- At most three new issues are listed, each titled `[runbooks] ...`.
- The same issues are on the Project, in Inbox.
- The run's summary (`gh run view "$run" --web`) shows the focus, the usage table and "Filed tonight". Zero findings is a valid result.

Open one issue: the first line of its body is hidden (the `agent-finding fp=...` marker), and an `@` in its text never shows as a link to a user.

## 6. Check that it doesn't repeat itself

Run the same focus again:

```bash
# on workstation, from the repo root
gh workflow run agent-findings.yml -f focus=runbooks
sleep 10
run=$(gh run list --workflow agent-findings.yml --limit 1 --json databaseId --jq '.[0].databaseId')
gh run watch "$run"
gh run view "$run" --web
```

**Verify:** under "Filed tonight", anything the agent found again shows as `Skipped ...: already #N`, and `gh issue list --label agent-finding` has no duplicates.

## 7. Each morning

Open the board:

```bash
# on workstation, from the repo root
project=NUMBER                        # the number of the Project: gh project list --owner "@me"
gh project view "$project" --owner "@me" --web
```

In an issue, an `@` at the start of a word carries an invisible zero-width space after it, so the model's text can't notify anyone. An `@` right after a letter or digit, as in `actions/checkout@<sha>`, is left as it is. The space sits after the `@`, so retyping only the `@` keeps it: in a command copied from an issue, delete the whole word (for example `"@me"`, quotes included) and type it again. The commands in this runbook can be pasted as they are.

For each card in Inbox:

- **Worth doing:** drag it to Accepted.
- **Not worth doing:** close it as not planned. That fingerprint (focus area and file) is never filed again.

  ```bash
  # on workstation, from the repo root, with N set to the issue number
  gh issue close N --reason "not planned"
  gh issue view N --json title,state,stateReason
  ```

  **Verify:** the title is the finding you meant, with `"state":"CLOSED"` and `"stateReason":"NOT_PLANNED"`. If it's the wrong issue, reopen it with `gh issue reopen N`; if the reason is wrong, reopen it and close it again with the right one.

- **Fix it:** on a branch, with `Fixes #N` in the commit body, so the pull request closes the issue when it merges and the card moves to Done.

  ```bash
  # on workstation, from the repo root
  git switch -c fix-short-topic
  # ... edit ...
  git add -A                            # -A, not commit -a: a fix may add a new file
  git commit -m "Fix the short topic" -m "Fixes #N"
  git push -u origin HEAD
  gh pr create --fill                   # one commit: its message becomes the PR body, with the Fixes line
  ```

  Then follow [runbook 09](09-ci.md) step 7 to merge and clean up, with `fix-short-topic` where its cleanup says `short-topic`.

**Verify** after the merge:

```bash
# on workstation, from the repo root, with N set to the issue number
gh issue view N --json state,stateReason --jq '[.state, .stateReason]'
```

It prints `["CLOSED","COMPLETED"]`. A finding closed as completed may be filed again later if the agent finds a new problem in the same area and file.

To pause the nightly runs, for example while you're away, and to resume them:

```bash
# on workstation, from the repo root
gh workflow disable agent-findings.yml
gh workflow enable agent-findings.yml
```

**Verify:**

```bash
# on workstation, from the repo root
gh workflow list --all
```

`agent-findings` shows `disabled_manually` while paused and `active` once resumed.

## 8. If something is stuck

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| `known` and `analyse` show as skipped | The run was started by someone other than the repo owner, or on a branch other than `main` (the guard in ADR-0016) | Expected; start it yourself, without `--ref` |
| `analyse` fails: "the CLAUDE_CODE_OAUTH_TOKEN secret is missing" or an authentication error | The secret is missing, expired or revoked | [Runbook 09](09-ci.md) step 2 again |
| `analyse` fails with `error_max_turns` | The focus area needed more reading than the cap of 50 turns | Run it again; if it keeps happening for one focus, narrow that focus in the prompt before raising `MAX_TURNS` |
| `analyse` fails: "returned no findings list" | The Claude Code version changed its JSON output | Check `.structured_output` in a local `claude -p --json-schema ... --output-format json` run with the pinned version |
| `file` fails: "could not add label" | Step 1 not done | Step 1 |
| Issues appear, but not on the board | Auto-add is off, or its filter differs | Step 3; auto-add only picks up issues created or changed after it was turned on: edit an older issue's label to pull it in |
| The same finding comes back under another issue | The agent named a different file for the same problem, so the fingerprint differs | Close the newer one as a duplicate: `gh issue close N --duplicate-of M`. Not as "not planned": that would block its area and file for good |
| No nightly runs at all | Scheduled workflows of a public repo stop after 60 days without activity, or the workflow is disabled | `gh workflow enable agent-findings.yml` |

## 9. Record it

- Tick the nightly-findings items in the [plan](../plan.md)'s repo tooling track.
- After two weeks, write a journal entry (`docs/journal/YYYY-MM-DD-nightly-agent-findings.md`): which findings were useful, which were noise, and roughly what a run used (claude.ai > Settings > Usage, and the usage table in each run's summary).
- Commit through a pull request ([runbook 09](09-ci.md) step 7).
