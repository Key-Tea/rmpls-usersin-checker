## Goal
Publish the "people in club" chart on GitHub Pages so it can be opened from any device, without this PC having to be on.

Stage 00 delivered a local proof of concept:
- `Get-UsersIn.ps1` logs in, reads `span#usersIn`, logs out, and can append a row to a CSV (`-CsvPath`).
- `log-usersin.cmd` appends one reading to `data/users_in.csv`, then runs `Build-Chart.ps1`.
- `Build-Chart.ps1` embeds one day's readings into `chart-template.html`, which produces `chart.html`.

This stage moves collection to GitHub Actions and serves the chart from GitHub Pages.

## Decisions already made (do not re-open)
1. **Collector = GitHub Actions cron.** A scheduled workflow runs `Get-UsersIn.ps1` with `pwsh` on `ubuntu-latest`. The local Windows scripts must keep working unchanged.
2. **Public repository, scrubbed.** GitHub Pages is free only for public repos, so nothing secret or personal may ever be committed (see "Step 0").
3. **The chart stays a static page** built by `Build-Chart.ps1` + `chart-template.html`. No frameworks, no build tooling beyond PowerShell.

## Design

### Branches
- `main`: code, docs, workflows. Humans commit here.
- `data`: an orphan branch holding only `users_in.csv` at its root. Only the workflow commits here, once per reading.
  Keeping the readings off `main` means the ~150 commits a day don't bury the code history.

### Workflow `.github/workflows/collect-and-deploy.yml`
Triggers:
- `schedule: cron: '*/10 * * * *'`: every 10 minutes (UTC). GitHub can delay or skip scheduled runs under load, so gaps are expected and acceptable.
- `workflow_dispatch`: manual run, used for testing.
- `push` to `main` with `paths` covering the scripts, the template and the workflow. This rebuilds the site after a code change, without taking a reading (use `if: github.event_name != 'push'` on the collect step).

Settings:
- `permissions: contents: write, pages: write, id-token: write`
- `concurrency: { group: collect, cancel-in-progress: false }`, so two runs never race on the `data` branch.
- `env: TZ: Europe/Warsaw`. Runners use UTC, and both scripts use local time: `Get-Date` sets the timestamp and the offset, and `Build-Chart.ps1`'s default `-Date` is "today". .NET on Linux respects `TZ`, so check the CSV timestamps end in `+01:00` (winter) or `+02:00` (summer).

Steps, in order:
1. `actions/checkout@v4` of `main`.
2. Check out the `data` branch into `./data-branch` (second `actions/checkout` with `ref: data`, `path: data-branch`).
3. **Collect** (skipped on `push`): run
   `pwsh ./Get-UsersIn.ps1 -CsvPath ./data-branch/users_in.csv -MaxJitterSeconds 30`
   with `REMPLUS_LOGIN` / `REMPLUS_PASSWORD` taken from repository secrets of the same names.
   The script appends an error row and exits 1 on failure. Capture the exit code instead of failing the step, so the failed reading is still committed and shown as a red tick on the chart. Fail the job at the very end if the reading failed, so it shows up in the Actions UI.
4. Commit and push `users_in.csv` to `data` as `github-actions[bot]`, with the message `reading <timestamp>`. Skip the commit when nothing changed.
5. **Build**: run `Build-Chart.ps1` with `-CsvPath ./data-branch/users_in.csv`, writing into `./_site/`:
   - `_site/index.html` is today's chart (Europe/Warsaw).
   - `_site/days/YYYY-MM-DD.html` is one page per day present in the CSV.
   - Add plain links in the template: previous day, next day, and "today" back to `index.html`. Add a `.nojekyll` file.
   The exact `Build-Chart.ps1` changes are below.
6. `actions/configure-pages@v5`, `actions/upload-pages-artifact@v3` (path `_site`), `actions/deploy-pages@v4`, in a `deploy` job with `environment: github-pages`.

Pushes made with `GITHUB_TOKEN` do not trigger other workflows. That's why collect, build and deploy live in one workflow; don't split them.

### Changes to `Build-Chart.ps1` / `chart-template.html`
- Add an `-All` switch (or a separate small wrapper `Build-Site.ps1`, the implementer's choice). It reads the CSV once, groups rows by date, renders one page per day plus `index.html` for today, and writes into `-OutDir`.
- Keep the current default behaviour (`chart.html` for today, next to the script) so `log-usersin.cmd` keeps working locally.
- Template: add `__PREV__` / `__NEXT__` / `__TODAY_LINK__` placeholders, which can be empty. Keep `<meta http-equiv="refresh" content="60">` on `index.html` only; a past day doesn't change.
- Keep using `.Replace()` placeholders and keep the existing `</` escaping of the embedded JSON. Error texts are untrusted server output.

### Small changes to `Get-UsersIn.ps1`
- `$UserAgent` currently contains a private phone number, and the repo will be public. Replace it with `remplus-users-in-checker/1.0 (every 10 min) | https://github.com/<owner>/<repo>`.
- Nothing else. Credentials already come from env vars (`REMPLUS_LOGIN` / `REMPLUS_PASSWORD`), and the script already works on PowerShell 7. Verify that on Linux: `[Net.ServicePointManager]` and `Add-Type System.Net.Http` must not throw.

### `.gitignore` on `main`
Add `chart.html`, `chart.html.tmp`, `_site/`, `data/`. Readings live on the `data` branch; local runs keep writing to `data/` on the machine, ignored by git.

## Step 0: scrub before anything is pushed (blocking)
The repo has **no commits yet**, so there is no history to rewrite. But the files currently staged include personal data:
- `docs/00-initial.md` contains the gym login (an email address) and a plaintext password. Replace them with: "Credentials: `credentials.json` locally (gitignored), `REMPLUS_LOGIN` / `REMPLUS_PASSWORD` repository secrets in CI." Then re-stage the file.
- `Get-UsersIn.ps1` contains a phone number in the User-Agent (see above).
- Before the first push, run `git grep -n -i -E "hasło|password\s*[:=]|@wp\.pl|\+48"` over the staged tree. It must return nothing except the parameter/env-var names in `Get-UsersIn.ps1`.
- `credentials.json` must stay untracked (`git check-ignore credentials.json` must print the path).
- Tell the user they may want to change the gym password, because it has been stored in plaintext in a working doc.

## To be done (in order)
1. Step 0 scrub.
2. Make the script and template changes above, and add a test script (see Testing).
3. Make the first commit on `main` (Conventional-style message, e.g. `feat: publish chart via GitHub Pages`).
4. **Ask the user** for the GitHub owner and repo name (suggested: `remplus-how-many`). Ask them either to install the GitHub CLI (`winget install GitHub.cli` then `gh auth login`, run by the user with `! ...`) or to create the empty public repo in the web UI themselves. The `gh` CLI is not installed on this machine at the moment.
5. Add the remote and push `main`.
6. Create the `data` branch: an orphan branch whose only file is `users_in.csv`, seeded with the existing local `data/users_in.csv`. Then push it.
7. Have the user set the repo secrets `REMPLUS_LOGIN` and `REMPLUS_PASSWORD` (Settings → Secrets and variables → Actions, or `gh secret set`). The agent must never print or echo the values.
8. Pages: Settings → Pages → Source = **GitHub Actions** (or `gh api -X POST repos/<owner>/<repo>/pages -f build_type=workflow`).
9. Trigger `workflow_dispatch`, then check (see Verification).
10. First release: tag `v1.0.0` on `main` and create a GitHub Release. The notes cover what the page shows, the Pages URL, the 10-minute cadence with possible gaps, and how to run it locally.

## Testing
- **Local, offline:** `tests/Test-BuildSite.ps1` builds from a fixture CSV (`tests/fixtures/users_in.csv`) covering two days, one failed reading, and one error text containing `</script>` and quotes. It asserts the following and exits non-zero on failure:
  - `index.html` and both `days/*.html` exist.
  - Each page's embedded `DATA` parses as JSON with the right number of points.
  - The `</script>` in the error text is escaped.
  - Prev/next links point at existing files.
  - It runs on both `powershell` 5.1 and `pwsh`.
- **Local, live:** `.\how-many.cmd` still prints a number, and `.\log-usersin.cmd` still appends a row and rebuilds `chart.html`. This is a regression check of stage 00.
- **CI:** the workflow runs `tests/Test-BuildSite.ps1` before the build step, and fails before deploying if it fails.

## Verification / when considered done
- A `workflow_dispatch` run is green. The `data` branch gained one commit with a new row whose timestamp is in Warsaw time and whose `users_in` is a number.
- `https://<owner>.github.io/<repo>/` shows today's chart including that reading, and the day links work.
- At least 3 consecutive scheduled runs have happened on their own. The interval is roughly 10 minutes; GitHub's delays are acceptable.
- A deliberately failed run (e.g. a temporarily wrong secret, then restored) appends an error row, the chart shows the red tick, the site still deploys, and the run is marked failed.
- `git log --all -p | grep` for the password, email and phone number finds nothing.
- Release `v1.0.0` exists and links to the Pages URL.

## Known risks (document in README, don't solve now)
- GitHub disables scheduled workflows in public repos after 60 days without repository activity. If the bot's commits to `data` turn out not to count, a manual re-enable is needed.
- Scheduled runs can be delayed 10-30 minutes at busy times, so the chart will have uneven spacing.
- The occupancy readings become publicly visible. The user accepted this by choosing a public repo.

---
Before starting, read `docs/00-initial.md` and the four scripts. Ask the user only at step 4, step 7, and anything that needs their GitHub account. Everything else is decided above.
