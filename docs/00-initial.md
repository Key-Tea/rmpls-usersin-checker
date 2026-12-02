## Goal
The goal of this stage is the proof of concept that we have ability to get the number of 'usersIn' in the gym.

Page that we want to check:
https://remplus-poznan1.cms.efitness.com.pl/na-terenie-klubu

When requested and not logged-in, it will redirect to:
https://remplus-poznan1.cms.efitness.com.pl/Login/SystemLogin?returnurl=https://remplus-poznan1.cms.efitness.com.pl/na-terenie-klubu

Credentials (on behalf of my user) to be put in the login form.
Credentials: `credentials.json` locally (gitignored), `REMPLUS_LOGIN` / `REMPLUS_PASSWORD` repository secrets in CI.

After logging in, there is no access token "to be taken from the Network tab". It looks like access token is stored in the secure (but not HTTP-only) cookie named 'ASPXAUTH_Cms'.

## To be done
Create a script that can be run on this machine (Windows) and will do the following:
1. Login the user
2. Get the current number <NUMBER> of users in the club (<span id="usersIn"><NUMBER></span>)
3. Print it to console
4. Logout the user
Errors are handled and printed to the output.

## When considered done
Script can be run on Windows and returns the numeric value of people in the club.

---
Decide whether opening and clicking through the browser is required for this task. As soon as you know it, let the user know about your decision (present a brief justification).  
Ask questions if anything from this spec requires clarification before you act start acting.