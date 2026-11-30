<p align="center">
  <a href="https://daylanes.app"><img src="assets/icon/AppIcon-1024.png" width="148" height="148" alt="Daylanes app icon"></a>
</p>

<h1 align="center">Daylanes</h1>

<p align="center">
  <b>Time tracking for you and your AI agents, side by side.</b><br>
  A native Mac app that shows your day in parallel lanes: your own work, every Codex and Claude Code thread, and what it all bills.
</p>

<p align="center">
  <a href="https://daylanes.app/download"><img src="https://img.shields.io/badge/Download_for_Mac-111111?style=for-the-badge&logo=apple&logoColor=white" alt="Download for Mac"></a>
  <a href="https://daylanes.app"><img src="https://img.shields.io/badge/daylanes.app-5856D6?style=for-the-badge&logo=safari&logoColor=white" alt="Visit daylanes.app"></a>
</p>

<p align="center">
  <a href="https://github.com/DomenicoDD/Daylanes/actions/workflows/ci.yml"><img src="https://github.com/DomenicoDD/Daylanes/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2AC561" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-native-F05138?logo=swift&logoColor=white" alt="Native Swift">
  <img src="https://img.shields.io/badge/MCP-local_server-5856D6" alt="Local MCP server">
  <a href="https://github.com/DomenicoDD/Daylanes/stargazers"><img src="https://img.shields.io/github/stars/DomenicoDD/Daylanes?style=flat&logo=github&color=F4A02A" alt="GitHub stars"></a>
</p>

<p align="center">
  <a href="https://daylanes.app/download"><b>Download</b></a> ·
  <a href="#interface-preview">Preview</a> ·
  <a href="#key-features">Features</a> ·
  <a href="#works-with-your-agents">Agents</a> ·
  <a href="#open-the-mac-app">Build from source</a> ·
  <a href="docs/GUIDE.md">Guide</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/readme/hero-dark.jpg">
    <img src="docs/readme/hero-light.jpg" alt="The Daylanes Timeline: your time, Codex, Claude Code and OpenCode threads, and billing, each in its own lane" width="960">
  </picture>
</p>

> [!TIP]
> **Black Friday:** Daylanes is 50% off with the code `BLACKFRIDAY` until December 1. [Get it on daylanes.app](https://daylanes.app/download).

---

## Interface preview

<p align="center">
  <img src="docs/readme/tour.gif" alt="A tour of Daylanes: Timeline, Overview, Diary, Review, Reports and Clients" width="820"><br>
  <sub><b>A quick tour</b> · Timeline, Overview, Diary, Review, Reports and Clients</sub>
</p>

<table>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/readme/overview-dark.png">
        <img src="docs/readme/overview-light.png" alt="Overview: the week's human time, agent runs, expenses and API value" width="100%">
      </picture>
      <br><sub><b>Overview</b> · the week at a glance: hours, agents, spend and API value</sub>
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/readme/diary-dark.png">
        <img src="docs/readme/diary-light.png" alt="Diary: a daily work log your agents write" width="100%">
      </picture>
      <br><sub><b>Diary</b> · a daily standup your agents write for each project</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/readme/review-dark.png">
        <img src="docs/readme/review-light.png" alt="Review: assign unassigned agent runs to a project" width="100%">
      </picture>
      <br><sub><b>Review</b> · send stray agent runs to the right project in one click</sub>
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/readme/reports-dark.png">
        <img src="docs/readme/reports-light.png" alt="Reports: an invoice-ready work report with PDF and CSV export" width="100%">
      </picture>
      <br><sub><b>Reports</b> · invoice-ready PDF and CSV for any client and period</sub>
    </td>
  </tr>
</table>

<p align="center"><sub>Screenshots use the sample data from the live demo on <a href="https://daylanes.app">daylanes.app</a> and follow your GitHub theme, light or dark.</sub></p>

## Key features

- 🛣️ **Parallel day lanes** · your time, each agent thread and two billing lanes (you and AI) on one timeline, so overlap is visible instead of hidden.
- 🤖 **20 coding agents, read locally** · Codex, Claude Code, OpenCode, Gemini CLI, Cline, Amp, Copilot CLI and more, straight from their history on your Mac.
- 💸 **Client billing that understands agents** · bill agents by time, by usage with a markup, or both, with a monthly cap per client.
- 🧾 **Reports and invoices** · PDF and CSV reports for a client, a project or a month, with human and agent lines kept apart.
- 💡 **What your AI really costs** · tokens, API-equivalent value at OpenRouter rates, real provider spend and your subscriptions in one place.
- ⏱️ **Automatic human time** · always-on tracking of the app, window and Chrome tab in front, with rules that route time to projects. Snooze when you step away.
- 📓 **Project diary** · Codex or Claude Code writes a daily standup for each project, on a schedule or from a copied prompt.
- 🔌 **Local MCP server and CLI** · ask your agents about your time and costs, or let them set up projects and rules. A plugin for Claude Code and Codex is included.
- 🔗 **Fits your stack** · GitHub repos and PRs, a Chrome extension, Toggl Track import, and AI provider usage from OpenRouter, fal, Replicate and others.
- 🔒 **Local-first** · one SQLite ledger on your Mac, credentials in the Keychain, no account and no cloud sync.

## Why Daylanes

More and more client work is done by agents running in parallel while you review, design and talk to the client. Time trackers see one thing at a time, and agent usage tools only see tokens. Neither answers the question a client actually asks: *what did this week cost, and who did the work?*

Daylanes puts both on the same timeline. You see the hours you spent, the threads your agents ran alongside you, and the invoice line each one turns into. If you already use Toggl Track, keep it: Daylanes imports its entries and shows them in your lane.

## Works with your agents

<p>
  <img src="https://img.shields.io/badge/Codex-111111" alt="Codex">
  <img src="https://img.shields.io/badge/Claude_Code-D97757" alt="Claude Code">
  <img src="https://img.shields.io/badge/OpenCode-3C3C43" alt="OpenCode">
  <img src="https://img.shields.io/badge/Gemini_CLI-4285F4" alt="Gemini CLI">
  <img src="https://img.shields.io/badge/GitHub_Copilot_CLI-24292F" alt="GitHub Copilot CLI">
  <img src="https://img.shields.io/badge/Cline-5856D6" alt="Cline">
  <img src="https://img.shields.io/badge/Amp-F4A02A" alt="Amp">
  <img src="https://img.shields.io/badge/Goose-2AC561" alt="Goose">
  <img src="https://img.shields.io/badge/Droid-8B5AF3" alt="Droid">
  <img src="https://img.shields.io/badge/Qwen_Code-615CED" alt="Qwen Code">
  <img src="https://img.shields.io/badge/Kimi-1A1A1A" alt="Kimi">
  <img src="https://img.shields.io/badge/Kilo-ED494A" alt="Kilo">
  <img src="https://img.shields.io/badge/and_8_more-8E8E93" alt="and 8 more">
</p>

Daylanes reads each agent's local history in read-only mode, prices every model on its own, and works with the agents closed. The [guide](docs/GUIDE.md#other-agents) lists every supported agent and where it reads from.

Your agents can ask Daylanes questions too. Add the [local MCP server](docs/GUIDE.md#cli-and-mcp), or install the plugin:

```sh
claude plugin marketplace add DomenicoDD/Daylanes && claude plugin install daylanes@daylanes
codex plugin marketplace add DomenicoDD/Daylanes
```

## Get Daylanes

**[Download for Mac](https://daylanes.app/download)** (Apple silicon and Intel, macOS 14 or later). The signed and notarized app starts with a **14-day free trial**. A licence is **$39**, or **$29** if you buy during the trial, and includes every future update on up to two Macs.

The source is MIT licensed, and you can build the app yourself for free.

## Open the Mac app

On macOS 14 or later, with Xcode or Apple Command Line Tools installed:

```sh
./bin/build-desktop
open build/Daylanes.app
```

The default build is free to use and requires no checkout or licence key. Both features below are off by default and can be enabled independently when compiling.

| Build flag | Effect when set to `1` |
|---|---|
| `TRACKER_ENABLE_PAYMENTS` | Adds the trial, Polar licensing and checkout. The official `bin/release` build enables it. See [Polar setup](docs/POLAR_SETUP.md) to use your own Polar organization and checkout worker. |
| `TRACKER_ENABLE_GOOGLE_CALENDAR` | Adds read-only Google Calendar. Use your own Google Cloud Desktop OAuth client. See [Google Calendar setup](docs/GOOGLE_CALENDAR_PLAN.md#enable-google-calendar-in-your-build). |

## Learn more

| | |
|---|---|
| 📘 [Guide](docs/GUIDE.md) | Every screen, billing, integrations, CLI, MCP, diary and tracking rules |
| 🔎 [MCP queries](docs/MCP_QUERIES.md) | Example calls for the local MCP server |
| 🧩 [Plugin](plugins/daylanes) | Daylanes for Claude Code, Codex and the ChatGPT desktop app |
| 🌐 [Chrome extension](chrome-integration/README.md) | Label Chrome profiles and tabs for tracking rules |
| 🤝 [Contributing](CONTRIBUTING.md) | Build, test and send a change |
| 🛡️ [Security](SECURITY.md) | Report a vulnerability |

---

<p align="center">
  <a href="LICENSE"><b>MIT License</b></a> · <a href="https://daylanes.app">daylanes.app</a> · <a href="mailto:support@daylanes.app">support@daylanes.app</a><br>
  <sub>© 2026 Domenico Marco Di Donna and Daylanes contributors</sub>
</p>
