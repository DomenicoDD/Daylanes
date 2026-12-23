# Changelog

What changed in each version of Daylanes for Mac. The same list is on [daylanes.app/changelog](https://daylanes.app/changelog), and the newest installer is on the [download page](https://daylanes.app/download).

Versions 0.4.9 and 0.6.1 were never released. Their changes are listed under 0.4.10 and 0.6.2.

## 0.7.1 · December 23, 2026

- **Automations no longer count as your time.** Prompts sent by a schedule, a script or another agent showed up as prompts from your phone, and were billed as your hours. Now only the prompts you send count.
- **Past days are corrected too.** The first import after the update re-reads the last 64 days of agent history, which can take a minute or more. If you invoiced your own hours from Daylanes 0.5.2 or later, check those totals again.

## 0.7.0 · December 21, 2026

- **Bill each client in its own currency.** Pick any currency for a client in its Billing settings or on the report page. Rates, invoices, PDF and CSV reports use that client’s currency.
- **One total in your currency.** The Billable total on the Timeline converts every client to your own currency with daily exchange rates, which Daylanes refreshes by itself. Hover it to see the amount per currency, or type your own rate to override one.
- **Change your default currency** in Settings → AI costs.

## 0.6.2 · December 17, 2026

- **Jump to any date.** Click the date on the Timeline, or press ⌘J, to pick a day, a week or a month. A strip of the week sits under the date in Day view, and ⌥⌘← / ⌥⌘→ move a day or a week at a time.
- **Weeks follow your Mac.** The first day of the week and week numbers come from macOS Language & Region settings.
- **Agent lanes stay current.** Daylanes reads new agent history every 5 minutes while it runs, so new agent sessions show up without a manual refresh.
- **Restart to Update works.** The app no longer freezes while it quits to install an update. If you are on 0.6.0 or older and it hangs, force-quit Daylanes once and the update finishes.

## 0.6.0 · December 14, 2026

- **A new look.** Daylanes opens on the Timeline, with Day and Week views and a row of totals for your time, agent time, billable time and time to assign. The Overview page is gone.
- **A lower price.** The app shows the new price: $19.99, or $9.99 during the 14-day trial.

## 0.5.3 · December 10, 2026

- **The Diary shows scheduled agents.** When Daylanes runs your agent on a schedule, the Diary says so instead of “No agent connected”. It also shows when a run is writing or has failed.
- **Older Diary schedules repair themselves.** They now point to the installed app.

## 0.5.2 · December 9, 2026

- **A calmer Timeline.** Each stretch of project work is one block, with its apps, windows and pauses in the side panel.
- **Prompts from your phone count.** When you prompt Claude Code or Codex away from your Mac, that time is tracked and billed as yours.
- **Clearer billing.** The billing panel explains how many minutes are billed and why waiting time isn’t.
- **Safer updates.** An update can no longer leave Daylanes missing from your Applications folder.

## 0.5.1 · December 9, 2026

- **Your licence stays saved** when the payment provider can’t verify it for a moment. Daylanes tries again by itself.

## 0.5.0 · December 9, 2026

- **Log time with a date and start time,** and see it on the Timeline.
- **Assign a whole repository at once.** Every clone of a GitHub repository goes to the same project, for past and future work.
- **Merge projects** that turned out to be the same one.
- **Faster update notice.** Daylanes checks every hour and asks once per version.

## 0.4.10 · December 4, 2026

- **Codex and Claude app time finds its project.** It takes the project its agent was working in.
- **“Always send” reaches back.** A new rule also sorts matching time from the last 8 weeks.
- **Older blocks name their source.** The Timeline shows the Slack workspace or Chrome profile for time recorded before 0.4.8, so “Always send” targets the right client.
- **Fewer, clearer blocks** in your Timeline column.

## 0.4.8 · December 3, 2026

- **Send a whole Slack workspace or one Chrome profile to a client** in one click.
- **Codex app time follows the thread on screen** and lands on that thread’s project.
- **The Timeline groups your time by project,** with the apps you used in the side panel.
- **The Diary header is easier to read.**

## 0.4.7 · December 1, 2026

- **Daylanes updates itself.** New versions download in the background, and one click on Restart to Update installs them. If you are on 0.4.6 or older, install this one by hand.
- **Diary retrospectives.** Your agents can write monthly, quarterly and yearly summaries, per project or for all projects together.
- **Diary fixes.** It shows which agents are connected and keeps each day’s notes on the right date.

## 0.4.6 · November 29, 2026

- **Sharper blocks.** With saved window titles turned on, a new block starts when the title or page changes, so each part can be sorted later.

## 0.4.5 · November 27, 2026

- **Agents can sort your time.** Over MCP they can assign recorded time, manage rules, and link Chrome profiles and Slack workspaces to clients.
- **Keep window titles, if you want.** A new privacy setting saves window titles and page addresses with your time. It is off by default, and you can delete what was saved.
- **Restyled Settings and menus,** with a simpler Connect an Agent window.
- **Automatic project rules match whole words.**

## 0.4.4 · November 26, 2026

- **A plugin for Claude Code and Codex,** so your agents can read your time and write your Diary.
- **Agent tools follow the app’s trial and licence.**

## 0.4.3 · November 25, 2026

- **A new look for the Diary,** with Markdown entries.
- **Easier Diary setup.** Copy a prompt, let Daylanes run it every day, or connect over MCP.
- **A glance from the menu bar.** The menu bar icon shows a quick view of your day.

## 0.4.2 · November 25, 2026

- **Every future update is included** in your licence.
- **Update checks.** Daylanes tells you when a new version is out.

## 0.4.1 · November 25, 2026

- **The project Diary.** Codex, Claude Code or another agent writes a daily work log for each project.

## 0.4.0 · November 25, 2026

- **Daylanes is open source** under the MIT License.
- **Rules for Chrome profiles.** Send a site to a project only when it is open in a given profile.
- **Do Not Track rules** keep an app or site out of your totals and out of review.

## 0.3.0 · November 23, 2026

- **Runs on Intel Macs** as well as Apple silicon.
- **AI provider usage.** Connect OpenRouter, fal, Higgsfield, Replicate or Ollama Cloud, and assign API keys to projects where the provider supports it.
- **Rules for installed apps.** Pick an app from a list and send its time to a project.
- **Open the chat behind agent work** in Codex or Claude.
- **Agents can set up tracking rules** over MCP.

## 0.2.0 · November 22, 2026

- **The first public release.** Your time and your AI agents’ work side by side in day lanes, with billing per client, PDF and CSV reports, and a local MCP server.
