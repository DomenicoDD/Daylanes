# Update checks

Daylanes looks for a newer version by downloading one small JSON file:

```
https://daylanes.app/updates/latest.json
```

It lives in the website repository at `site/updates/latest.json`, so it ships with the same site
deploy that updates the download page.

## When the app checks

- 10 seconds after the main window opens, then every hour while the app runs, and shortly after the
  Mac wakes from sleep.
- When someone chooses **Daylanes > Check for Updates…**. This always answers: "up to date",
  "version X is available", or "couldn't check".

The request sends no install ID, licence key or usage data. The only identifying detail is the
`User-Agent: Daylanes/<version>` header.

When the feed names a newer version than `CFBundleShortVersionString`, an **Update available**
pill appears at the bottom of the sidebar.

## Installing in the app

Official builds (`TRACKER_PAYMENTS`, Developer ID signed, running from a writable folder such as
Applications) then update themselves (`desktop/UpdateInstaller.swift`):

1. The DMG for this Mac's architecture downloads in the background into
   `~/Library/Caches/com.domenicodidonna.tracker/Updates/<version>/`. The pill shows the progress.
2. The app checks it: the SHA-256 from the feed when listed, then the app inside the image must be
   signed by the **same Apple team** as the running copy with the same bundle ID, pass Gatekeeper
   (`spctl`, so it must be notarized), be exactly the feed's version and be newer than this one.
3. The pill reads **Restart to Update**. One click starts a small helper script and quits Daylanes;
   the pill can't start a second swap while Daylanes is quitting, and the script holds a lock
   (`swap.lock` in the update folder) so only one copy ever runs. It waits for the app to exit and then:
   - checks the downloaded app is complete (Info.plist, executable, the expected version,
     `codesign --verify --deep --strict`); if not, it stops without touching the installed app;
   - copies it next to the installed app as a hidden `.Daylanes.app.incoming-<pid>` and checks that
     copy the same way, so the swap itself never crosses volumes;
   - renames the installed app to `.Daylanes.app.previous-<pid>` and the new copy to `Daylanes.app`;
   - checks the app now in place, and only then moves the old one to
     `~/Library/Caches/com.domenicodidonna.tracker/Updates/<version>/Previous.app` (kept until the
     next download) and opens Daylanes. Any failure along the way puts the old app back and opens it.

   Every step, with its exit status and any error, is appended to `~/Library/Logs/Daylanes/update.log`.

Data, settings, the licence and the Keychain items live outside the app bundle, so they stay as they
are. The bundle ID and signing team don't change, so macOS keeps the Accessibility permission.

When the copy can't replace itself (opened from the DMG or Downloads, a folder it can't write to, or
an ad hoc signed build), clicking the pill shows the notes, the reason and a **Download** button,
which opens the DMG for this Mac's architecture (or `page` if that architecture has no DMG).
**Check for Updates…** offers **Install and Restart**, which downloads straight away and restarts
when ready. If anything fails, it offers the manual download instead.

Builds from source (no `TRACKER_PAYMENTS`) never install anything; they open the GitHub repository.

No extra signing key is needed: the Developer ID signature and notarization that every release
already has are what the app checks. Copies older than the first version with this feature (0.4.6
and earlier) still need one manual install to get it.

Every licence includes all future updates, so the app never checks the licence before offering one.

## The feed

```json
{
  "version": "0.4.1",
  "released": "2026-11-25",
  "notes": "One or two sentences on what changed.",
  "page": "https://daylanes.app/download",
  "downloads": {
    "arm64": "https://downloads.daylanes.app/Daylanes-0.4.1-arm64.dmg",
    "x86_64": "https://downloads.daylanes.app/Daylanes-0.4.1-x86_64.dmg"
  },
  "sha256": {
    "arm64": "64 hex characters, printed by bin/release",
    "x86_64": "…"
  }
}
```

Only `version` is required. Without a `downloads` entry for its architecture a copy can't install the
update itself and offers `page` instead. `sha256` is optional but recommended; `bin/release` prints
both lines. Versions compare number by number (`0.10.0` is newer than `0.9.9`),
and anything after a hyphen is ignored.

## Publishing a release

1. Build, notarize and upload both DMGs to R2 (`bin/release arm64`, `bin/release x86_64`).
2. Add the version to the top of `CHANGELOG.md`, written for the people who use the app.
3. In the website repository, update the download page links **and** `site/updates/latest.json`
   in the same PR. Copy `CHANGELOG.md` to `site/pages/changelog.md` and run
   `python3 site/pages/build.py`, which writes `/changelog` and the notes on `/download`.
4. Publish the GitHub Release on the commit the installers were built from. `bin/release-notes 0.7.1`
   prints its text; the tag is `v0.7.1`.
5. Deploy the site. Running copies (0.4.11 and later) notice the update within an hour, or at their next launch. Older
   copies check every 6 hours.

Publish the feed only after the DMGs are reachable, or the Download button leads to a 404.

## Why not Sparkle

Sparkle 2 would need an EdDSA key pair, an appcast and a framework embedded into a build that is
compiled with plain `swiftc`. Daylanes isn't sandboxed, so replacing its own bundle needs none of
Sparkle's helper services, and the Developer ID plus notarization checks give the same protection
against a tampered download. Delta updates and installing into folders that need an admin password
are what Sparkle would add.
