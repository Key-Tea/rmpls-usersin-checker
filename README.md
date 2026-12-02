# rmpls-usersin-checker

How many people are in the Rem Plus Poznań club right now, and how that changed over the day.

**Live chart:** https://key-tea.github.io/rmpls-usersin-checker/

## How it works
- A GitHub Actions workflow (`.github/workflows/collect-and-deploy.yml`) runs every 10 minutes.
  It logs in to the club's eFitness page, reads `span#usersIn`, logs out (`Get-UsersIn.ps1`),
  and appends one row to `users_in.csv` on the **`data`** branch.
- The same run builds a static site (`Build-Chart.ps1 -All`) and deploys it to GitHub Pages:
  `index.html` is today's chart (Europe/Warsaw); `days/YYYY-MM-DD.html` has one page per past day.
- A failed reading is still recorded (as an error row, a red tick on the chart), and the run is marked failed.

Credentials come from the repository secrets `REMPLUS_LOGIN` / `REMPLUS_PASSWORD`.

## Running locally (Windows)
Put credentials in `credentials.json` next to the scripts (gitignored):
```json
{ "Login": "...", "Password": "..." }
```
- `how-many.cmd`: prints the current number.
- `log-usersin.cmd`: appends a reading to `data\users_in.csv` and rebuilds `chart.html` (today, reloads every minute).
- `pwsh ./Build-Chart.ps1 -All -OutDir ./_site`: builds the full site from `data\users_in.csv`.
- `pwsh ./tests/Test-BuildSite.ps1`: offline test of the site build (also works on Windows PowerShell 5.1).

## Known risks
- GitHub disables scheduled workflows in public repos after 60 days without repository activity.
  If the bot's commits to `data` don't count as activity, re-enable the workflow manually in the Actions tab.
- Scheduled runs can be delayed by 10-30 minutes at busy times, so readings may be unevenly spaced.
- The occupancy readings are publicly visible (public repo + Pages).
