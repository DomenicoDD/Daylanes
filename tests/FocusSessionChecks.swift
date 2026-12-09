import Foundation

@main
struct FocusSessionChecks {
    static let origin = Date(timeIntervalSince1970: 1_790_000_000)
    static let editor = ForegroundApp(id: "editor", name: "Editor")
    static let browser = ForegroundApp(id: "browser", name: "Browser")

    static func observation(_ elapsed: Double, app: ForegroundApp? = editor,
                            idle: Double = 0, clockJump: Double = 0) -> FocusObservation {
        FocusObservation(at: origin.addingTimeInterval(elapsed + clockJump), uptime: elapsed, app: app, idle: idle)
    }

    struct Block: TimelineBlock {
        let id: String
        let startedAt: Double
        let endedAt: Double
        var project: String? = nil
        var client: String? = nil
        var ignored = false
    }

    /// The You lane draws a few readable stretches instead of a chip per app switch.
    static func timelineGrouping() {
        let minute = 60_000.0
        func block(_ id: String, _ from: Double, _ length: Double, project: String? = nil, ignored: Bool = false) -> Block {
            Block(id: id, startedAt: from * minute, endedAt: (from + length) * minute, project: project, ignored: ignored)
        }
        // Short unassigned switches a few minutes apart become one block to review, even when each is
        // under 30 seconds; a lone short glance stays off the calendar.
        let review = TimelineGrouping.groups([block("a", 0, 0.3), block("b", 3, 0.4), block("c", 8, 1), block("d", 30, 0.2)])
        assert(review.map { $0.map(\.id) } == [["a", "b", "c"]])
        // Short time without a project inside project work, and short stretches after it, join the project's block.
        let mixed = TimelineGrouping.groups([block("p1", 0, 2, project: "Site"), block("r1", 2, 1), block("p2", 4, 2, project: "Site"),
                                             block("r2", 7, 1)])
        assert(mixed.map { $0.map(\.id) } == [["p1", "r1", "p2", "r2"]])
        assert(TimelineGrouping.lead(mixed[0]) == .project("Site"))
        // A short reply in another project and a little ignored time fold into the stretch around them.
        let switching = TimelineGrouping.groups([block("s1", 0, 2, project: "Site"), block("o1", 3, 2, project: "Other"),
                                                 block("s2", 6, 2, project: "Site"), block("i1", 9, 1, ignored: true),
                                                 block("i2", 12, 1, ignored: true)])
        assert(switching.map { $0.map(\.id) } == [["s1", "o1", "s2", "i1", "i2"]])
        assert(TimelineGrouping.shares(switching[0]).map(\.lead) == [.project("Site"), .project("Other"), .ignored])
        // Real work on another project stays its own block, and blocks never overlap.
        let long = TimelineGrouping.groups([block("a1", 0, 20, project: "Site"), block("b1", 20, 15, project: "Other"),
                                            block("a2", 36, 20, project: "Site"), block("g", 40, 0.5)])
        assert(long.map { $0.map(\.id) } == [["a1"], ["b1"], ["a2", "g"]])
        // Mostly time without a project stays a block to review, even with a little project time inside.
        let review2 = TimelineGrouping.groups([block("u1", 0, 6), block("s", 6, 1, project: "Site"), block("u2", 7, 6)])
        assert(review2.count == 1 && TimelineGrouping.lead(review2[0]) == .review(client: nil))
        // More than ten minutes apart stays apart.
        assert(TimelineGrouping.groups([block("x", 0, 1, project: "Site"), block("y", 12, 1, project: "Site")]).count == 2)
    }

    static func main() {
        timelineGrouping()
        var focus = FocusSession()
        assert(focus.observe(observation(0, idle: 118)).isEmpty)
        assert(focus.observe(observation(1, idle: 119)).isEmpty)
        let cut = focus.observe(observation(3, idle: 121))
        assert(cut.count == 1 && cut[0].closed && cut[0].end == origin.addingTimeInterval(2))
        assert(focus.observe(observation(4, idle: 122)).isEmpty)
        assert(focus.observe(observation(5, idle: 0.4)).isEmpty)
        assert(focus.activeBlock?.start == origin.addingTimeInterval(4.6))

        let switched = focus.observe(observation(6, app: browser))
        assert(switched.first?.app == editor && switched.first?.end == origin.addingTimeInterval(6))
        assert(focus.observe(observation(7, app: browser)).isEmpty)
        let skipped = focus.observe(observation(60, app: browser))
        assert(skipped.first?.end == origin.addingTimeInterval(7))

        assert(focus.observe(observation(61, app: browser)).isEmpty)
        let clockChanged = focus.observe(observation(62, app: browser, clockJump: -3600))
        assert(clockChanged.first?.end == origin.addingTimeInterval(61))

        focus = FocusSession()
        _ = focus.observe(observation(0))
        _ = focus.observe(observation(1))
        let ignored = focus.observe(observation(2, app: nil))
        assert(ignored.first?.end == origin.addingTimeInterval(2))
        assert(focus.observe(observation(3, app: nil)).isEmpty)
        assert(focus.stop().isEmpty)

        focus = FocusSession()
        _ = focus.observe(observation(0, idle: 119))
        let earlyInput = focus.observe(observation(2, idle: 1.5))
        assert(earlyInput.isEmpty && focus.activeBlock?.end == origin.addingTimeInterval(2))

        focus = FocusSession()
        _ = focus.observe(observation(0, idle: 119))
        let lateInput = focus.observe(observation(2, idle: 0.5))
        assert(lateInput.first?.end == origin.addingTimeInterval(1))
        assert(focus.activeBlock?.start == origin.addingTimeInterval(1.5))

        focus = FocusSession()
        var workBrowser = observation(0, app: browser)
        workBrowser.client = "Work"
        _ = focus.observe(workBrowser)
        var otherBrowser = observation(1, app: browser)
        otherBrowser.client = "Other"
        let profileSwitch = focus.observe(otherBrowser)
        assert(profileSwitch.count == 1 && profileSwitch[0].client == "Work")
        let unmapped = focus.observe(observation(2, app: browser))
        assert(unmapped.count == 1 && unmapped[0].client == "Other" && focus.activeBlock == nil)

        let slackURL = "https://app.slack.com/client/TWORKSPACE/CCHANNEL"
        let slackTitle = "#website (Channel) - Acme - Slack"
        let websiteRule = FocusRule(id: "slack-browser", field: "url", keyword: slackURL, appScope: nil,
                                    tag: nil, project: "Website")
        let desktopRule = FocusRule(id: "slack-desktop", field: "window", keyword: slackTitle, appScope: nil,
                                    tag: nil, project: "Website", appID: SlackTrackingContext.desktopAppID)
        assert(FocusRule.match(rules: [websiteRule], app: "Chrome", title: nil,
                               tab: TabAddress(slackURL + "?thread_ts=1.23")) == websiteRule)
        assert(FocusRule.match(rules: [desktopRule], app: "Slack", appID: SlackTrackingContext.desktopAppID,
                               title: "(4) " + slackTitle) == desktopRule)
        assert(FocusRule.match(rules: [desktopRule], app: "Slack", appID: SlackTrackingContext.desktopAppID,
                               title: "#website (Channel) - Another workspace - Slack") == nil)

        // A workspace rule from the block popover catches every conversation in that workspace only.
        let acme = SlackTrackingContext.desktop("(2) Ana Rossi - Acme - Slack")!.workspace
        assert(acme == SlackWorkspace(id: nil, name: "Acme"))
        assert(SlackTrackingContext.desktop("#general (Channel) - Acme - Slack")!.workspace == acme)
        let acmeTarget = AlwaysSendTarget.make(appName: "Slack", appID: SlackTrackingContext.desktopAppID, slack: acme,
                                               chromeProfileID: nil, chromeProfileName: nil)
        assert(acmeTarget.label == "Acme in Slack" && acmeTarget.field == "window" && acmeTarget.keyword == "- Acme - Slack")
        assert(acmeTarget.saveArguments(project: "Acme", existing: nil) == [
            "save-rule", "--field=window", "--keyword=- Acme - Slack", "--project=Acme",
            "--app-id=\(SlackTrackingContext.desktopAppID)", "--app-scope=Slack"])
        let workspaceRule = FocusRule(id: "slack-workspace", field: "window", keyword: "- Acme - Slack", appScope: "Slack",
                                      tag: nil, project: "Acme", appID: SlackTrackingContext.desktopAppID)
        assert(acmeTarget.existing(in: [workspaceRule]) == workspaceRule)
        assert(acmeTarget.saveArguments(project: "Other", existing: workspaceRule).suffix(2) == ["--id", "slack-workspace"])
        assert(FocusRule.match(rules: [workspaceRule], app: "Slack", appID: SlackTrackingContext.desktopAppID,
                               title: "(3) Ana Rossi - Acme - Slack") == workspaceRule)
        assert(FocusRule.match(rules: [workspaceRule], app: "Slack", appID: SlackTrackingContext.desktopAppID,
                               title: "#general (Channel) - Big Acme - Slack") == nil)
        // Slack adds "1 new item" while messages are unread. Rules and the workspace ignore it.
        let unread = "qa (Channel) - Acme - 1 new item - Slack"
        assert(SlackTrackingContext.desktop(unread)?.desktopName == "Acme")
        assert(SlackTrackingContext.ruleTitle(unread) == "qa (Channel) - Acme - Slack")
        assert(SlackTrackingContext.ruleTitle("Threads - Acme - 12 new items - Slack") == "Threads - Acme - Slack")
        // A huddle adds a speaker after "Slack", and unread conversations start with "* ".
        assert(SlackTrackingContext.ruleTitle("* builds (Channel) - Acme - Slack 🔊") == "builds (Channel) - Acme - Slack")
        assert(SlackTrackingContext.desktop("builds (Channel) - Acme - Slack 🔊")?.desktopName == "Acme")
        assert(SlackTrackingContext.desktop("Slack - Slack Tips - Slackbot") == nil)
        assert(SlackTrackingContext.ruleTitle("* note - Docs") == "* note - Docs")
        assert(FocusRule.match(rules: [workspaceRule], app: "Slack", appID: SlackTrackingContext.desktopAppID,
                               title: SlackTrackingContext.ruleTitle(unread)) == workspaceRule)
        // A channel rule is more specific than its workspace's rule.
        assert(FocusRule.match(rules: [workspaceRule, desktopRule], app: "Slack", appID: SlackTrackingContext.desktopAppID,
                               title: slackTitle) == desktopRule)
        let browserTarget = AlwaysSendTarget.make(appName: "Google Chrome", appID: "com.google.Chrome",
                                                  slack: SlackTrackingContext.browser(slackURL)!.workspace,
                                                  chromeProfileID: "Profile 2", chromeProfileName: "Work")
        assert(browserTarget.field == "url" && browserTarget.keyword == "https://app.slack.com/client/TWORKSPACE"
               && browserTarget.label == "this Slack workspace")

        // Chrome: one profile at a time, ahead of a rule for all of Chrome but behind site rules.
        let profileTarget = AlwaysSendTarget.make(appName: "Google Chrome", appID: "com.google.Chrome", slack: nil,
                                                  chromeProfileID: "Profile 20", chromeProfileName: "CYBERWAVE")
        assert(profileTarget.label == "Google Chrome profile “CYBERWAVE”")
        assert(profileTarget.saveArguments(project: "Cyberwave", existing: nil).contains("--chrome-profile-id=Profile 20"))
        let allChrome = FocusRule(id: "chrome", field: "app", keyword: "Google Chrome", appScope: nil, tag: nil,
                                  project: "Personal", appID: "com.google.Chrome")
        let cyberwaveChrome = FocusRule(id: "chrome-cw", field: "app", keyword: "Google Chrome", appScope: nil, tag: nil,
                                        project: "Cyberwave", appID: "com.google.Chrome", chromeProfileID: "Profile 20")
        let site = FocusRule(id: "site", field: "domain", keyword: "linkedin.com", appScope: nil, tag: nil, project: "Sales")
        assert(profileTarget.existing(in: [allChrome, cyberwaveChrome]) == cyberwaveChrome)
        assert(FocusRule.match(rules: [allChrome, cyberwaveChrome], app: "Google Chrome", appID: "com.google.Chrome",
                               title: nil, chromeProfileID: "Profile 20") == cyberwaveChrome)
        assert(FocusRule.match(rules: [allChrome, cyberwaveChrome], app: "Google Chrome", appID: "com.google.Chrome",
                               title: nil, chromeProfileID: "Profile 18") == allChrome)
        assert(FocusRule.match(rules: [cyberwaveChrome, site], app: "Google Chrome", appID: "com.google.Chrome", title: nil,
                               tab: TabAddress("https://www.linkedin.com/feed/"), chromeProfileID: "Profile 20") == site)
        let plainTarget = AlwaysSendTarget.make(appName: "Figma", appID: "com.figma.Desktop", slack: nil,
                                                chromeProfileID: nil, chromeProfileName: nil)
        assert(plainTarget.label == "Figma" && !plainTarget.isPartOfApp
               && plainTarget.saveArguments(project: "Design", existing: nil)
                   == ["save-rule", "--field=app", "--keyword=Figma", "--project=Design", "--app-id=com.figma.Desktop"])

        let wholeSlack = AlwaysSendTarget.make(appName: "Slack", appID: SlackTrackingContext.desktopAppID, slack: nil,
                                               chromeProfileID: nil, chromeProfileName: nil)
        assert(wholeSlack.label == "all of Slack" && !wholeSlack.isPartOfApp && wholeSlack.keyword == "Slack")

        // Codex: the window shows the thread, and the thread's agent work decides the project.
        let threads = CodexThreads.projects([(title: "Assess  CryptoScreen Hardening", project: "Privacy Screen"),
                                             (title: "Build workspace right panel", project: "Cyberwave"),
                                             (title: "Shared name", project: "A"), (title: "Shared name", project: "B")])
        assert(threads == ["Assess CryptoScreen Hardening": "Privacy Screen", "Build workspace right panel": "Cyberwave"])
        let threadRule = CodexThreads.rule(title: "Assess CryptoScreen Hardening", projects: threads)
        assert(threadRule?.project == "Privacy Screen" && threadRule?.appID == CodexThreads.appID && threadRule?.field == "window")
        assert(CodexThreads.rule(title: "Build workspace…", projects: threads)?.project == "Cyberwave")
        assert(CodexThreads.rule(title: "ChatGPT", projects: threads) == nil)
        assert(CodexThreads.rule(title: "Shared name", projects: threads) == nil)

        // Switching workspaces starts a new block, switching channels in one workspace doesn't.
        let slackApp = ForegroundApp(id: SlackTrackingContext.desktopAppID, name: "Slack")
        var slackSession = FocusSession()
        func inSlack(_ elapsed: Double, _ workspace: SlackWorkspace) -> FocusObservation {
            var next = observation(elapsed, app: slackApp)
            next.slack = workspace
            return next
        }
        _ = slackSession.observe(inSlack(0, acme))
        assert(slackSession.observe(inSlack(1, acme)).isEmpty)
        let workspaceSwitch = slackSession.observe(inSlack(2, SlackWorkspace(id: nil, name: "Other")))
        assert(workspaceSwitch.count == 1 && workspaceSwitch[0].slack == acme)
        let slackJSON = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(workspaceSwitch[0])) as! [String: Any]
        assert(slackJSON["slack_workspace"] as? String == "Acme" && slackJSON["slack_workspace_id"] == nil)

        let appRule = FocusRule(id: "app", field: "app", keyword: "browser", appScope: nil,
                                tag: nil, project: "General")
        let client = FocusRule(id: "client", field: "window", keyword: "café client", appScope: "browser",
                               tag: "Review", project: "Client")
        let other = FocusRule(id: "other", field: "window", keyword: "cafe client", appScope: "browser",
                              tag: nil, project: "Other")
        assert(FocusRule.match(rules: [appRule, client], app: "Browser", title: "CAFE CLIENT / Report") == client)
        assert(FocusRule.match(rules: [appRule, client], app: "Browser", title: nil) == appRule)
        assert(FocusRule.match(rules: [appRule, client, other], app: "Browser", title: "Café Client") == nil)
        assert(FocusRule.match(rules: [client], app: "Editor", title: "Café Client") == nil)

        // Titles and addresses add up per block when the recorder passes them
        var titled = FocusSession()
        func seen(_ elapsed: Double, _ title: String) -> FocusObservation {
            var next = observation(elapsed)
            next.detail = ActivityDetail(title: title, address: "")
            return next
        }
        _ = titled.observe(seen(0, "Plan"))
        _ = titled.observe(seen(2, "(2) Plan"))
        let planBlock = titled.observe(seen(3, "Inbox"))
        // A counter in front of the title is the same window; a new title starts a new block.
        assert(planBlock.count == 1 && planBlock[0].end == origin.addingTimeInterval(3))
        assert(planBlock[0].details[ActivityDetail(title: "Plan", address: "")] == 2)
        assert(planBlock[0].details[ActivityDetail(title: "(2) Plan", address: "")] == 1)
        _ = titled.observe(seen(5, "Inbox"))
        let inboxBlock = titled.stop()
        assert(inboxBlock.first?.start == origin.addingTimeInterval(3) && inboxBlock.first?.details.count == 1)
        assert(ActivityDetail(title: "• (12) Slack", address: "").place == "Slack")
        assert(ActivityDetail(title: "Doc", address: "https://a.example/x").place == "https://a.example/x")
        // Without kept titles, blocks still split only by app and rule.
        var plain = FocusSession()
        _ = plain.observe(observation(0))
        assert(plain.observe(observation(1)).isEmpty && plain.observe(observation(2)).isEmpty)

                // Automatic name rules match whole words only; saved window rules still match any part of the title.
        let named = FocusRule(id: "auto:project:Tracker", field: "window", keyword: "Tracker", appScope: nil,
                              tag: nil, project: "Tracker", automatic: "project")
        func automatic(_ title: String) -> FocusRule? {
            if case let .matched(rule) = FocusRule.resolve(rules: [], app: "Editor", title: title, automatic: [named]) { return rule }
            return nil
        }
        assert(automatic("Tracker – main.swift") == named && automatic("Open (Tracker)") == named)
        assert(automatic("BugTracker") == nil && automatic("Trackers list") == nil && automatic("tracker2") == nil)
        assert(automatic("Trackers and Tracker") == named)
        let saved = FocusRule(id: "saved", field: "window", keyword: "Tracker", appScope: nil, tag: nil, project: "Tracker")
        assert(FocusRule.match(rules: [saved], app: "Editor", title: "BugTracker") == saved)

        let installed = FocusRule(id: "installed", field: "app", keyword: "Browser", appScope: nil,
                                  tag: nil, project: "Installed", appID: "com.example.browser")
        let rules = [appRule, installed, client]
        assert(FocusRule.match(rules: rules, app: "Browser", appID: "com.example.other", title: nil) == appRule)
        assert(FocusRule.match(rules: rules, app: "Browser", appID: "com.example.browser", title: nil) == installed)
        assert(FocusRule.match(rules: rules, app: "Renamed", appID: "com.example.browser", title: nil) == installed)
        assert(FocusRule.match(rules: rules, app: "Browser", appID: "com.example.browser", title: "Café Client") == client)
        let conflict = FocusRule(id: "conflict", field: "app", keyword: "Browser Renamed", appScope: nil,
                                 tag: nil, project: "Other", appID: "com.example.browser")
        assert(FocusRule.match(rules: rules + [conflict], app: "Browser", appID: "com.example.browser", title: nil) == nil)
        let exactWindow = FocusRule(id: "exact-window", field: "window", keyword: "café client", appScope: "Browser",
                                    tag: nil, project: "Exact", appID: "com.example.browser")
        assert(FocusRule.match(rules: [client, exactWindow], app: "Renamed", appID: "com.example.browser",
                               title: "Café Client") == exactWindow)
        assert(FocusRule.match(rules: [client, exactWindow], app: "Browser", appID: "com.example.other",
                               title: "Café Client") == client)

        let unified = ForegroundApp(id: "com.openai.codex", name: "ChatGPT")
        let classic = ForegroundApp(id: "com.openai.chat", name: "ChatGPT")
        let codexRule = FocusRule(id: "codex", field: "app", keyword: "Codex", appScope: nil, tag: nil, project: "Code")
        let chatRule = FocusRule(id: "chat", field: "app", keyword: "ChatGPT", appScope: nil, tag: nil, project: "Chat")
        assert(unified.displayName == "Codex" && classic.displayName == "ChatGPT")
        assert(FocusRule.match(rules: [codexRule], app: unified.name, appID: unified.id, title: nil) == codexRule)
        assert(FocusRule.match(rules: [chatRule], app: unified.name, appID: unified.id, title: nil) == chatRule)
        assert(FocusRule.match(rules: [codexRule], app: classic.name, appID: classic.id, title: nil) == nil)

        focus = FocusSession()
        var first = observation(0, app: browser)
        first.match = client
        _ = focus.observe(first)
        var second = observation(2, app: browser)
        second.match = appRule
        let ruleChange = focus.observe(second)
        assert(ruleChange.first?.match == client && ruleChange.first?.end == origin.addingTimeInterval(2))
        var third = observation(3, app: browser)
        third.match = appRule
        _ = focus.observe(third)
        assert(focus.stop().first?.match == appRule)

        let domain = FocusRule(id: "domain", field: "domain", keyword: "example.com", appScope: nil,
                               tag: nil, project: "Client")
        let url = FocusRule(id: "url", field: "url", keyword: "https://app.example.com/portal", appScope: nil,
                            tag: "Review", project: "Portal")
        let address = TabAddress("https://APP.EXAMPLE.COM:443/portal/doc?access_token=secret#fragment")
        let ignoredApp = FocusRule(id: "ignored-app", field: "app", keyword: "Browser", appScope: nil,
                                   tag: nil, project: nil, appID: "com.example.browser")
        assert(FocusRule.match(rules: [ignoredApp, domain, url], app: "Browser", appID: "com.example.browser",
                               title: nil, tab: address) == ignoredApp)
        let ignoredPage = GitHubPage(tab: TabAddress("https://github.com/test/project/pull/1")!,
                                    routes: ["test/project": GitHubRoute(project: "Portal", pullRequests: [:])])!
        let ignoredBlock = FocusBlock(app: browser, start: origin, match: ignoredApp,
                                      github: ignoredPage, client: "Work", end: origin.addingTimeInterval(3))
        let encoded = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(ignoredBlock)) as! [String: Any]
        assert(encoded["ignored"] as? Bool == true && encoded["match"] == nil && encoded["github"] == nil && encoded["client"] == nil)
        assert(address?.path == "/portal/doc")
        assert(FocusRule.match(rules: [appRule, domain, url], app: "Browser", title: nil, tab: address) == url)
        assert(FocusRule.match(rules: [domain, url], app: "Browser", title: nil,
                               tab: TabAddress("https://app.example.com/portal-extra")) == domain)
        assert(TabAddress("https://example.com.other.test/")?.matches(domain: "example.com") == false)
        assert(TabAddress("http://app.example.com/portal")?.matches(prefix: url.keyword) == false)
        assert(TabAddress("https://app.example.com:8443/portal")?.matches(prefix: url.keyword) == false)
        let workProfile = FocusRule(id: "work", field: "domain", keyword: "mail.google.com", appScope: nil,
                                    tag: nil, project: "Work", chromeProfile: "Work")
        let personalProfile = FocusRule(id: "personal", field: "domain", keyword: "mail.google.com", appScope: nil,
                                        tag: nil, project: "Personal", chromeProfile: "Personal")
        let legacyMailWindow = FocusRule(id: "legacy", field: "domain", keyword: "mail.google.com", appScope: "Work",
                                         tag: nil, project: "Legacy Window")
        let profileInbox = TabAddress("https://mail.google.com/mail/u/0/")
        let mailRules = [workProfile, personalProfile, legacyMailWindow]
        assert(FocusRule.match(rules: mailRules, app: "Google Chrome", title: nil, tab: profileInbox,
                               chromeProfile: "work") == workProfile)
        assert(FocusRule.match(rules: mailRules, app: "Google Chrome", title: nil, tab: profileInbox,
                               chromeProfile: "Personal") == personalProfile)
        assert(FocusRule.match(rules: mailRules, app: "Google Chrome", title: nil, tab: profileInbox,
                               chromeWindow: "Work") == legacyMailWindow)
        assert(FocusRule.match(rules: mailRules, app: "Google Chrome", title: nil, tab: profileInbox) == nil)
        assert(TabAddress("chrome://settings") == nil)

        // Only tabs that need intervention appear on the day timeline.
        var savedTab = ChromeObservation(address: profileInbox!, windowName: "Work", profile: "Work",
                                         app: browser, title: nil)
        assert(savedTab.rulePrompt == .create)
        savedTab.rematch(rules: [workProfile], automatic: [], routes: [:])
        assert(savedTab.resolution.rule == workProfile && savedTab.rulePrompt == nil)
        savedTab.rematch(rules: [workProfile, legacyMailWindow], automatic: [], routes: [:])
        assert(savedTab.rulePrompt == .reviewConflict && savedTab.resolution.rule == nil)
        savedTab.rematch(rules: [personalProfile], automatic: [], routes: [:])
        assert(savedTab.rulePrompt == .create)
        savedTab.rematch(rules: [appRule], automatic: [], routes: [:])
        assert(savedTab.resolution.rule == appRule && savedTab.rulePrompt == nil)

        let chromeProfileRule = FocusRule(id: "chrome", field: "domain", keyword: "mail.google.com", appScope: nil,
                                          tag: nil, project: "Client", chromeProfileID: "Profile 12")
        savedTab.rematch(rules: [chromeProfileRule], automatic: [], routes: [:])
        assert(savedTab.rulePrompt == .create)
        savedTab.profileID = "Profile 12"
        savedTab.rematch(rules: [chromeProfileRule], automatic: [], routes: [:])
        assert(savedTab.resolution.rule == chromeProfileRule && savedTab.rulePrompt == nil)
        savedTab.profileID = "Profile 13"
        savedTab.rematch(rules: [chromeProfileRule], automatic: [], routes: [:])
        assert(savedTab.rulePrompt == .create)

        let privateWindow = ChromeTabs.readWindow(frontID: { "1" }, properties: { property, _ in
            if property == .url { fatalError("Tried to read an Incognito URL") }
            return "incognito"
        })
        assert(privateWindow == .privateWindow)
        let normalWindow = ChromeTabs.readWindow(frontID: { "1" }, properties: { property, id in
            assert(id == "1")
            switch property {
            case .mode: return "normal"
            case .url: return "https://app.example.com/portal/doc"
            case .windowName: return "Work"
            }
        })
        assert(normalWindow == .tab(TabAddress("https://app.example.com/portal/doc")!, windowName: "Work"))
        let newTab = ChromeTabs.readWindow(frontID: { "1" }, properties: { property, _ in
            property == .mode ? "normal" : "chrome://newtab/"
        })
        assert(newTab == .normalWindow)
        assert(address?.originAndPath == "https://app.example.com/portal/doc")
        let workMail = FocusRule(id: "work", field: "domain", keyword: "mail.google.com", appScope: "Client Mail",
                                 tag: "Email", project: "Client")
        let personalMail = FocusRule(id: "personal", field: "domain", keyword: "mail.google.com", appScope: "Personal",
                                     tag: nil, project: "Personal")
        let inbox = TabAddress("https://mail.google.com/mail/u/0/#inbox")
        assert(FocusRule.match(rules: [workMail, personalMail], app: "Chrome", title: nil,
                               tab: inbox, chromeWindow: "client mail") == workMail)
        assert(FocusRule.match(rules: [workMail, personalMail], app: "Chrome", title: nil,
                               tab: inbox, chromeWindow: "Personal") == personalMail)
        assert(FocusRule.match(rules: [workMail, personalMail], app: "Chrome", title: nil, tab: inbox) == nil)

        let routes = ["owner/repo": GitHubRoute(project: "Repo project", pullRequests: ["42": "PR project"])]
        let githubPR = GitHubPage(tab: TabAddress("https://github.com/Owner/Repo/pull/42/files?secret=1")!, routes: routes)
        let githubRepo = GitHubPage(tab: TabAddress("https://github.com/owner/repo/issues/42")!, routes: routes)
        assert(githubPR?.match(in: routes)?.project == "PR project")
        assert(githubRepo?.match(in: routes)?.project == "Repo project")
        assert(GitHubPage(tab: TabAddress("https://github.com.evil.test/owner/repo/pull/42")!, routes: routes) == nil)
        assert(GitHubPage(tab: TabAddress("https://github.com/other/repo/pull/42")!, routes: routes) == nil)
        assert(FocusRule.match(rules: [appRule], app: "Browser", title: nil,
                               githubMatch: githubPR?.match(in: routes)) == appRule)
        let githubAddress = TabAddress("https://github.com/owner/repo/pull/42")!
        let profileRoute = FocusRule(id: "github-work", field: "domain", keyword: "github.com",
                                     appScope: nil, tag: nil, project: "UK work", chromeProfile: "Work")
        let fallback = githubPR?.match(in: routes)
        assert(FocusRule.match(rules: [profileRoute], app: "Chrome", title: nil, tab: githubAddress,
                               chromeProfile: "Work", githubMatch: fallback) == profileRoute)
        assert(FocusRule.match(rules: [profileRoute], app: "Chrome", title: nil, tab: githubAddress,
                               chromeProfile: "Personal", githubMatch: fallback) == fallback)
        var repoSession = FocusSession()
        var prObservation = observation(0, app: browser)
        prObservation.github = githubPR
        prObservation.match = githubPR?.match(in: routes)
        assert(repoSession.observe(prObservation).isEmpty)
        var repoObservation = observation(3, app: browser)
        repoObservation.github = githubRepo
        repoObservation.match = githubRepo?.match(in: routes)
        let prBlock = repoSession.observe(repoObservation).first
        assert(prBlock?.github?.number == 42 && prBlock?.match?.project == "PR project")

        var window = 0
        let switchedWindow = ChromeTabs.readWindow(frontID: {
            window += 1
            return String(window)
        }, properties: { property, _ in property == .mode ? "normal" : "https://app.example.com/portal" })
        assert(switchedWindow == .unavailable)
        print("Focus session checks passed")
    }
}
