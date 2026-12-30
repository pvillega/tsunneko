import SwiftUI

/// The text of the Help window: a tutorial, a guide per screen and a glossary.
///
/// It describes what the app does now, not what is planned. When a change renames a screen,
/// button or setting, or changes how the app behaves, update the matching text here in the same
/// change (AGENTS.md, "Help"). Strings are `LocalizedStringKey`, so they can be translated later
/// and render inline Markdown (`**bold**`, `*italic*`).
@MainActor
struct HelpTopic: Identifiable {
  enum ID: String, CaseIterable {
    case tutorial, whyReminders, menu, now, inbox, today, mainWindow, goals, rituals, board
    case stats, achievements, guide, settings, data, intelligence, mcp
    case glossary
    #if APP_STORE
      case privacy
    #endif
  }

  enum Block {
    case heading(LocalizedStringKey)
    case text(LocalizedStringKey)
    /// A numbered list.
    case steps([LocalizedStringKey])
    case bullets([LocalizedStringKey])
    /// A glossary entry: the term, then its definition.
    case term(LocalizedStringKey, LocalizedStringKey)
  }

  let id: ID
  let title: LocalizedStringKey
  let symbol: String
  let blocks: [Block]

  static let tutorialTopics: [HelpTopic] = [tutorial, whyReminders]
  static let guideTopics: [HelpTopic] = [
    menu, now, inbox, today, mainWindow, goals, rituals, board, stats, achievements, guide,
    settings, data, intelligence, mcp,
  ]
  #if APP_STORE
    static let referenceTopics: [HelpTopic] = [glossary, privacy]
  #else
    static let referenceTopics: [HelpTopic] = [glossary]
  #endif
  static let all = tutorialTopics + guideTopics + referenceTopics

  static func topic(_ id: ID) -> HelpTopic { all.first { $0.id == id }! }

  /// Text that differs in the Mac App Store build, which has no Codex and doesn't read
  /// Calendar's own travel time (`APP_STORE`, project.yml).
  static func byBuild(personal: LocalizedStringKey, store: LocalizedStringKey)
    -> LocalizedStringKey
  {
    #if APP_STORE
      store
    #else
      personal
    #endif
  }

  /// Lines only the personal build shows.
  static func personalOnly(_ items: [LocalizedStringKey]) -> [LocalizedStringKey] {
    #if APP_STORE
      []
    #else
      items
    #endif
  }
}

// MARK: Tutorial

extension HelpTopic {
  static let tutorial = HelpTopic(
    id: .tutorial, title: "Tutorial for newcomers", symbol: "graduationcap",
    blocks: [
      .text(
        "Tsunneko answers one question: **what should I do now?** It shows one thing at a time in the menu bar, and works around your calendar so you never have to pick from a long list."
      ),
      .heading("How this workflow fits together"),
      .bullets([
        "**Reminders** holds your tasks, so you can see them on every Apple device and Reminders sends the notifications. *Why tasks live in Reminders* explains this choice.",
        "**Calendar** holds your fixed commitments. Tsunneko only reads it and never changes an event.",
        "**Tsunneko** keeps everything else in its own database on this Mac: the inbox, areas, projects, how much of your week each project should get, the plan order, snoozes, estimates and what you did.",
        "It follows GTD (Getting Things Done): **capture** everything into an inbox, **clarify** each item into a next action, then **engage** by working from one pick. Rituals keep it current: daily planning, a shutdown, a Weekly Review and an Annual Review.",
        "**Goals** sit above projects, as in GTD's horizons of focus: what you want to achieve this year, in the next two years and in the long term. Projects serve goals, next actions move projects, and the reviews check that your projects still serve what matters.",
        "Nothing is ever deleted. Dropping a task completes its reminder and marks it dropped.",
      ]),
      .heading("1. Set up (once)"),
      .steps([
        "Click the Tsunneko icon in the menu bar. If asked, click **Grant access** and allow Reminders and Calendar.",
        "Click **Start** on the “Set up your areas, goals, lists and calendar” banner. Setup goes from what matters down to the details, as GTD does; the Goals step is optional, and the linking step appears only when you have goals and projects to link, so without goals it is five screens.",
        "**Areas**: the parts of your life your time goes to. Work, Personal and Free time are created for you. Click one to change its name, kind or hours per week. During work hours work comes first; outside them, personal and free time come first.",
        "**Goals** (optional): if you already have a goal in mind, click **Set a goal first…** and say what done looks like and why it matters. Otherwise click **Continue to Reminders lists**; you can add goals later in the main window's **Goals** tab.",
        "**Reminders lists**: give each list a role, such as an area, a new project, Someday / Maybe, Waiting For, or **Not used** to have Tsunneko ignore it. Select a list to see what is in it. Your lists stay yours: nothing moves out of them, and new tasks go into Tsunneko's own lists.",
        "**Projects and goals** (only when you have goals and projects): pick the goal each project serves, or leave **No goal**.",
        "**Calendar**: say what your repeating and all-day events are (time off, birthday, anniversary, busy, info only, ignore), one tab per calendar. Entries filled in from their names are highlighted: check them. This is stored only in Tsunneko.",
        "**Preview and apply**: check what will happen and click **Apply**. A snapshot of every reminder is saved first. Apply saves the list roles and project links; areas, goals and calendar classifications are saved as you edit them.",
      ]),
      .text(
        "Opening setup again later (main window › **Rituals** › **Set up (onboarding)** › **Open**) shows what is saved, with **Open** beside each section, so you change only what you need."
      ),
      .text(
        "Then open **Settings…** (in **More…** at the bottom of the menu) and check your work days and hours, the ritual times, which calendars can take over the Now view, and on the Lists tab the role of each Reminders list, including which hold Someday / Maybe and Waiting For. On the General tab, **Create ritual reminders** makes Reminders notify you when a ritual is due."
      ),
      .heading("2. Capture everything"),
      .text(
        "Type anything on your mind into the capture field under the pane and press Return or click **Add**. It goes to the **Inbox**, not to Reminders yet. A **Saved to Inbox** notice under the field offers **Undo** for 8 seconds; the item is removed, though it still counts as captured in Stats. On **Now**, a **Just captured** note under the field shows it, with **Someday**, **Clarify** (opens the Inbox) and **Leave in Inbox**. The line under the field shows what was understood, for example:"
      ),
      .bullets([
        "`Call Ana friday 10am` sets a time on Friday.",
        "`Renew passport tomorrow` hides the item until tomorrow.",
        "`Send report due 2026-12-18` sets a real deadline.",
        "`#garden` puts it in your project called Garden; `@work` puts it in the Work area.",
        "Paste a list and each line becomes its own inbox item.",
      ]),
      .heading("3. Clarify the inbox"),
      .text(
        "Open the **Inbox** pane (⌘3). The first item is ready to file: reword it as a next action starting with a verb (“Email Ana the draft”), choose where it belongs, and click **Next action**, **Someday** or **Waiting for**. For a time, a “not before” date, a real deadline or an estimate, click **Clarify…** instead. Either way the reminder goes into Tsunneko's own list for the project or area, such as “Errands · Tsunneko”."
      ),
      .heading("4. Work from Now"),
      .text(
        "The **Now** pane (⌘1) shows one task, with a line above its title saying which project it belongs to and why it was picked. Click **Done** (⌘Return) when it's finished. If you can't do it now, **Snooze…** hides it for a while and lets you leave a note on where you were. The **Change status…** menu sends it to Waiting For, Someday or back to the inbox, or drops it."
      ),
      .text(
        "Ten minutes before you need to leave for a calendar event, the countdown in the row under the task turns amber. When it is time to leave, the event takes over the pane until it ends. If a project has been left behind, a line names it, says it is behind its share this week, and **Swap to this project** makes its next task the pick."
      ),
      .heading("5. Keep it current with rituals"),
      .bullets([
        "**Daily planning** (each work day): look at today's calendar and put today's tasks in order by comparing them two at a time.",
        "**Shutdown** (end of the work day): see what you did, send loose ends to the inbox, check what you are waiting for.",
        "**Weekly Review** (once a week): empty the inbox, check duplicates, projects and limits, check in on your goals, order the week's tasks, and look at Someday.",
        "**Annual Review** (once a year, 1 January unless you change it): close or drop goals, move goals whose target year now fits another horizon, and add new ones.",
      ]),
      .text(
        "A banner appears in the menu when a ritual is due. Click **Start**, or **Skip** if not today. If you ignore it, it goes away by itself (after 4 hours for the daily ones, 2 days for the Weekly Review, 2 weeks for the Annual Review)."
      ),
      .heading("6. Say what your projects are for"),
      .text(
        "Click **Goals** at the bottom of the menu to open the main window on its Goals tab, and click **Add goal…**. Write the outcome, when it counts as done, and **why it matters to you**. Choose its area and horizon (**This year**, **Next two years** or **Long term**), and tick the projects that serve it. Goals do not change what Now picks; they make the Weekly Review ask whether your time goes where you want it."
      ),
      .heading("7. Look wider when you need to"),
      .text(
        "**Today** (⌘2) shows today's calendar and the next few tasks of each project, to spot work you can run in parallel. The **Projects board** (a tab of the main window, opened with the window button at the bottom of the menu) shows every active project, how much of its weekly time it got, and which ones are being left behind."
      ),
    ])
}

// MARK: Why Reminders

extension HelpTopic {
  static let whyReminders = HelpTopic(
    id: .whyReminders, title: "Why tasks live in Reminders", symbol: "bell",
    blocks: [
      .text(
        "Tsunneko keeps your tasks in Apple's Reminders instead of a task list of its own. That gives you:"
      ),
      .bullets([
        "**Your tasks everywhere.** Each task is an ordinary reminder, so you see it in Reminders on your Mac, iPhone, iPad and Apple Watch.",
        "**Siri.** Say “Remind me to…” as usual. If the reminder lands in a list that has a role, it arrives in the inbox at the next sync.",
        "**Nothing extra to lose.** Your tasks are kept and synced like any other reminder. If you stopped using Tsunneko, they would still be in Reminders. Its own database holds only the planning around them, and the inbox until you clarify it.",
        "**Alerts that already work.** Reminders and Calendar notify you, on every device, with the alert settings you already have.",
      ]),
      .heading("Why Tsunneko sends no alerts"),
      .text(
        "Reminders and Calendar already alert you. Alerts from Tsunneko as well would mean two for the same thing, and one more app to silence. So Tsunneko shows what to do when you look at it, and leaves alerts to those apps. To be alerted when a ritual is due, use **Create ritual reminders** in Settings › General."
      ),
      .heading("Other apps and double alerts"),
      .text(
        "Other apps can read the same Reminders and Calendar. Some send their own alerts, so if Apple's alerts are on too you may get two for one item. What their makers say:"
      ),
      .bullets([
        "**BusyCal** and **Fantastical** show your reminders and events and can alert you themselves. Both advise turning off Calendar and Reminders in System Settings › Notifications when you use their alerts. Or keep their alerts off and let Apple's apps alert you.",
        "**Things**, **OmniFocus**, **TickTick** and **Due** can import from a Reminders list, but then delete or complete the original reminder. Don't let them import from a list Tsunneko uses.",
        "Check each device, Mac and iPhone, so that only one app alerts you about each item.",
      ]),
    ])
}

// MARK: Guide

extension HelpTopic {
  static let menu = HelpTopic(
    id: .menu, title: "The menu-bar window", symbol: "menubar.rectangle",
    blocks: [
      .text(
        "Click the Tsunneko icon in the menu bar to open Tsunneko. From top to bottom:"
      ),
      .bullets([
        "**Banners** for setup (with **Start**) and, when some of your lists have nothing left to do, one with **Review**.",
        "**The guide's bubble**, when your guide has something to say, with **Not today**. See *The guide*.",
        "After **Done**, when **Ask how long a task took after Done** is on, the question **Shorter**, **About right** or **Longer**.",
        "**Banners** for setup and for rituals that are due, each with **Start** and, for rituals, **Skip**.",
        "Today's date and time, and the **Now**, **Today** and **Inbox** tabs, also on ⌘1 to ⌘3. The Inbox tab shows how many items wait.",
        "The pane you chose.",
        "**Capture field**: type and press Return or click **Add** to add to the inbox. See *Inbox and Clarify* for what it understands.",
        "Errors, if any, in red.",
        "At the bottom: when it last synced and what changed, then **Weekly Review** (starts it at any time), **Goals** (opens the main window on its Goals tab), the window button (**Open the main window**: Goals, Projects board, Someday, Rituals and Stats), the question mark for Help, and **More…** with **Sync now**, **Settings…** and **Quit Tsunneko**.",
      ]),
      .text(
        "Tsunneko syncs with Reminders and Calendar when they change, every 5 minutes, when the Mac wakes, and when you choose **Sync now** in **More…**."
      ),
      .text(
        "Without access to Reminders and Calendar, the window shows **Grant access** instead. If you denied access before, macOS does not ask again: turn Tsunneko on in System Settings › Privacy & Security › Reminders and in › Calendars."
      ),
      .text(
        "With **Show countdown in the menu bar** on (Settings › General › Menu bar), the menu-bar icon shows the minutes until your next commitment starts, such as “45m”, or until it is time to leave when the event has a travel time, from the time you choose in **Start counting down**."
      ),
      .text(
        "With **Show the Now task in the menu bar** on (on by default, in the same place), the title of what Now shows sits next to the icon: the task, or the commitment that takes over. A title too long for the menu bar shows in parts that change every 3 seconds. With **Hide the title when the menu bar is full** on, the icon shows alone while the front app's menus leave no room for the title, or while macOS hides any menu-bar item behind «, and the title comes back once there is room; macOS asks you to allow Tsunneko in Privacy & Security › Accessibility first, and until you do the title shows as before."
      ),
    ])

  static let now = HelpTopic(
    id: .now, title: "Now: one thing to do", symbol: "scope",
    blocks: [
      .text(
        "The Now pane shows exactly one thing: the task to do next, or the calendar commitment that is about to start. Above it you may see today's all-day events and missed appointments, and a day strip with a line for now. Below it, the next commitment with a countdown, and a line for a project that is behind with **Swap to this project**."
      ),
      .heading("Heads-up before a commitment"),
      .bullets([
        "In the 10 minutes before it is time to leave for the next commitment (its start, or its start minus travel time), the countdown in the row under the task turns amber. It says **Next in N min** and when it starts, or **Leave in N min** and **Leave by** a time when the event has a travel time. The task stays where it is.",
        "In the menu bar, the icon becomes a clock during those 10 minutes, or a car when there is travel time; the car stays until the event starts.",
        "When it is time to leave, the commitment takes over the pane. While you still need to get there it shows in red as **Time to go**, with when to leave if it has a travel time; once it starts it shows **Happening now**.",
      ]),
      .heading("The task card"),
      .bullets([
        "Above the title: its project (or area, for a single action) and why it was picked: “Its time has come”, “Untouched N working days”, “Behind its share”, or “First in your work plan” (or your plan).",
        "Under the title: the likely estimate and how many minutes it leaves spare before your next commitment starts, or before it is time to leave when it has a travel time (the same minutes as the menu-bar countdown). It turns amber and says how many minutes over when the likely estimate no longer fits.",
        "**Done** (⌘Return) completes the reminder. The task's likely estimate counts as time worked on its project; with no estimate, nothing is counted.",
        "**Snooze…** hides the task for an hour, until later today (3 hours), until tomorrow morning or until next week. Mornings start at your work start time. You can leave a ready-to-resume note; it shows with a bookmark when the task comes back.",
        "**Change status…**: **Waiting for** moves it to Tsunneko's Waiting For list, **Someday** to its Someday / Maybe list, **Back to inbox** returns it to the inbox, and **Drop** completes the reminder and marks it dropped. Dropping a routine asks first: **Skip this time** or **Stop repeating**. A reminder in one of your own lists stays there; only its status changes.",
      ]),
      .heading("How the pick is made"),
      .steps([
        "A timed calendar event takes over from its start time minus its travel time (when it is time to leave), until it ends. Free, cancelled and declined events, all-day events, events you marked done or skipped, and events classified as time off, info only or ignore never take over. In Settings you can limit this to some calendars.",
        "An appointment reminder takes over from its time until its likely estimate (or 30 minutes) has passed.",
        "Otherwise only tasks that can be done now count: next actions whose “not before” date, snooze and time have passed, in an active project whose availability window is open. Work tasks don't count on a day off.",
        "A cue whose time came within the last hour goes first.",
        "During work hours work tasks rank first; outside them, personal and free-time tasks do. The other kind still appears when nothing else is available.",
        "Among those, a project that has been left behind gets the pick. Otherwise the first task in your plan order wins: the order from FVP, then the nearest real deadline, then the oldest.",
      ]),
      .heading("Around the card"),
      .bullets([
        "**Time to go / Happening now**: the commitment's start, and while you still need to get there, how long until it starts and its travel time. **Done** and **Skip** hide an event from the Now and Today panes; the calendar is not changed.",
        "**All-day events** for today show as a strip with **Done** and **Skip**.",
        "**Missed**: appointments from earlier days that were not done. Mark them **Done** or **Drop** them; they never move to another day by themselves.",
        "**Next commitment**: under the task, the next event or appointment with its times on the left and a countdown on the right to its start, or to when to leave if it has a travel time.",
        "**“*Project* · Behind its share this week”**: a project behind its share that the pick did not serve. **Swap to this project** makes its next task the first in your plan. It does not override the work-hours rule.",
        "“Nothing to do right now” means no next action is available: clarify the inbox or take the break.",
      ]),
    ])

  static let inbox = HelpTopic(
    id: .inbox, title: "Inbox and Clarify", symbol: "tray",
    blocks: [
      .heading("Capture"),
      .text(
        "Everything you type in the capture field goes to the inbox, kept only in Tsunneko until you clarify it. Pasting several lines adds one item per line; list bullets are removed. The line under the field shows what was understood:"
      ),
      .bullets([
        "**Days**: `today`, `tomorrow` (or `tmr`), a weekday such as `friday` or `fri` (the next one, today included), or a date such as `2026-12-18`. `sun`, `sat` and `wed` are read as days only after `due` or `on`, so \"sun cream\" stays in the title; `on` before a day is part of it. A day alone hides the item until that day.",
        "**Times**: `10am`, `9:30pm`, `21:00` or `at 9am`. A time alone that has already passed today means tomorrow. A timed item is a cue unless you clarify it as an appointment.",
        "**Deadlines**: `due` followed by a day (and optionally a time).",
        "**Project and area**: `#name` for a project and `@name` for an area. Write spaces as `-` or `_`; the start of a name is enough when it matches only one. A `#tag` that matches nothing stays in the title.",
        "Words are English only. Prices such as 12.50 are not read as times.",
      ]),
      .text(
        "Reminders you add directly in Reminders, to a list that has a role, also arrive in the inbox at the next sync (or straight into Someday or Waiting For when added to those lists)."
      ),
      .heading("Duplicates"),
      .bullets(
        [
          "When Apple's on-device model is available, it checks new captures and marks a likely duplicate. Choose **Merge** or **Keep both**."
        ]
          + personalOnly([
            "**Find duplicates** asks Codex to check the inbox and next actions together."
          ])
          + [
            "Merging keeps one task and adds the other's title to its notes. The other one is dropped, never deleted. Nothing merges without your click.",
          ]),
      .heading("Clarify"),
      .text(
        "The first item shows at the top of the pane, ready to file. Reword it as a next action starting with a verb, choose where it belongs under **Belongs to** (an area's single actions or one of its projects), then click **Next action**, **Someday** or **Waiting for**. A notice under the capture field names where it went, with **Undo** for 8 seconds; nothing is written to Reminders until then, or until you file or capture something else or close the menu. The **Someday** button on the **Just captured** note works the same way."
      ),
      .text(
        "For more, click **Clarify…** on the first item, or **Clarify** on any other. Write the next action starting with a verb, then answer *Is it actionable?*:"
      ),
      .bullets([
        "**Next action**: choose an area and, if it belongs to one, a project (or *Single action*). Optional: **Not before** (hidden until that day; when the item's reminder has a date, it starts on that date), **At a time of day** as a *cue* or an *appointment*, an estimate in minutes written as min-likely-max, such as `15-30-60`, and, below it, **Real deadline (rare)**. A task can have both a Not before date and a deadline.",
        "**Waiting for**: say who you are waiting for. The reminder goes to Tsunneko's Waiting For list, with the project name in its notes.",
        "**Someday**: the reminder goes to Tsunneko's Someday / Maybe list.",
        "**Done (< 2 min)**: if it takes less than two minutes, do it now and record it as done.",
        "**Drop**: not worth keeping. The reminder is completed and the task marked dropped.",
      ]),
      .text(
        "**Save** (⌘Return) creates the reminder in Tsunneko's own list for the project, the area, Waiting For or Someday / Maybe, named like “Errands · Tsunneko” and created the first time. A reminder that came from one of your own lists is renamed if you changed its title, but stays in your list. While the form is open, Codex suggests an estimate if the field is empty; edit it if you know better."
      ),
    ])

  static let today = HelpTopic(
    id: .today, title: "Today", symbol: "sun.max",
    blocks: [
      .text(
        "Today shows the shape of the day, to spot work you can run in parallel. It does not choose for you; Now does."
      ),
      .bullets([
        "Three tiles: **free today**, **in meetings** and **planned load** (planned work against free time, in percent). Then a day strip with a line for now.",
        "Today's all-day events, with **Done** and **Skip**.",
        "**Calendar**: today's timed events and appointment reminders in order. Past ones are dimmed; the next one is highlighted with “in Xm”.",
        "Then the next 3 tasks of each active project that can be done at some point today, projects with the most planned hours first, then each area's single actions. Each project header shows **on share**, or how far behind its share it is (such as “−1:30 behind”, in orange when it is being left behind). A project with no share figure shows **behind** when it is being left behind.",
        "The likely estimate shows next to a task; **Done** completes it.",
      ]),
    ])

  static let mainWindow = HelpTopic(
    id: .mainWindow, title: "The main window", symbol: "macwindow",
    blocks: [
      .text(
        "The window button at the bottom of the menu (**Open the main window**) opens a normal window you can move, resize and keep open beside your work. The sidebar has six tabs, and the window reopens on the last one you used:"
      ),
      .bullets([
        "**Goals**: your goals by horizon, and where you add and edit them. See *Goals*.",
        "**Projects board**: every active project and how its week is going. See *Projects board*.",
        "**Someday**: Someday projects, with **Activate**, and Someday / Maybe items, with **Make it a next action**. The Weekly Review's Get creative step shows the same lists.",
        "**Rituals**: **Start** for Daily planning, Shutdown, Weekly Review and Annual Review at any time, and **Open** for **Set up (onboarding)**.",
        "**Stats**: what you got done, by week, month or year. See *Stats*.",
        "**Achievements**: the badges you have earned and the ones still ahead. It is there only while **Earn achievements** is on. See *Achievements*.",
      ]),
      .text(
        "Now, Today, Inbox and capture stay in the menu-bar window, where they are one click away."
      ),
    ])

  static let stats = HelpTopic(
    id: .stats, title: "Stats", symbol: "chart.bar.xaxis",
    blocks: [
      .text(
        "The **Stats** tab of the main window shows what you did, from Tsunneko's own history. Choose **Week**, **Month** or **Year** at the top, and use the arrows to go back. Weeks start on the day your Mac starts the week; months are calendar months; a year runs from one **Annual Review** date (Settings › General) to the next."
      ),
      .heading("Highlights"),
      .bullets([
        "Up to three cards, what you finished first: **Done**, then **Goals achieved** (or **Neglected projects** you returned to), then a change of 10 points or more in **Daily plan** or **Now picks** when both periods had at least 10 tasks, and a miss at the bottom: **Missed deadlines** whenever you missed one, even if you also missed one the period before; otherwise **Missed appointments**, when the period before had none or has no data.",
        "While a period is under way, today included, it is compared with the same point in the period before: this week so far against last week up to the same day, this year so far against the same date last year. A finished period is compared with the whole period before.",
        "When the period before has no data, the page says so instead of comparing.",
      ]),
      .heading("Streaks"),
      .bullets([
        "Below Highlights, **Streaks** shows four habits as they stood at the end of the period you are looking at, or today while it is under way (**Streaks as of today**): **Daily planning**, **Shutdown**, **A task done** (at least one task done that day) and **Weekly Review**. **This run** counts the days (weeks for the Weekly Review) kept in a row by then; **Best run** is the longest by then. The dots show the two weeks up to then, or eight weeks for the Weekly Review. These are the same numbers the CSV export and the MCP **stats** tool give for that period.",
        "Days that are not work days (Settings › General), holidays and calendar time off pause a streak: they neither add to it nor break it. A Weekly Review counts on any day of its week, and a whole week off needs none.",
        "Each week has one **safety net** for the daily habits, and each month one for the Weekly Review (the month the week ends in): the first miss is covered and the run goes on. A later miss ends the run, but keeping the habit three days in a row (two weeks for the Weekly Review) afterwards **heals** it and joins the runs back together. Another miss before then ends that chance, even when a safety net covers it.",
        "Only kept days add to a run; covered, healed and paused days only connect it.",
        "The CSV export and the MCP **stats** tool also give each streak's run and best run as they stood at the end of each day, week, month and year (the Weekly Review has no day rows), as `streak.dailyPlanning`, `streak.shutdown`, `streak.taskDone` and `streak.weeklyReview` followed by `.current` or `.best`, in days (weeks for the Weekly Review). A run healed later keeps the number it had on the day, and a Weekly Review counts toward the month or year its week ends in.",
      ]),
      .heading("Estimates"),
      .text(
        "With **Ask how long a task took after Done** on (Settings › General › Estimates and duplicates), marking a task that has an estimate Done in the menu asks whether it took **Shorter**, **About right** or **Longer**. Answering is optional; the question goes away after 20 seconds or with its close button. If you reopen the task first, a late answer records nothing. All stats, the CSV and the MCP **stats** tool show, per estimate size (up to 15 minutes, 16 to 60 minutes, over an hour), how many you answered and the share of each answer, as well as tasks done without an estimate and the average range between minimum and maximum. Tasks completed in Reminders before this was added count as unknown."
      ),
      .heading("All stats"),
      .text(
        "**Data since** shows when Tsunneko started tracking each measure. A bold date falls after the start of the selected period. If tracking began on Thursday, the first week's total covers only Thursday onward. **No data** in this column means tracking hasn't started."
      ),
      .text(
        "Compare this period with the one before. Below the totals, **By area**, **By project** and **By goal** show **Done** and **Dropped** where those links were recorded at the time. Merges never count as drops. A task can appear in all three breakdowns, so don't add them together."
      ),
      .text(
        "**By project** also shows **Times left behind**, **Times revisited**, **Swaps** and **Total time neglected**. **Average time to recover** uses only returns that Tsunneko can match to the start of a gap. Without a match it shows “No data”."
      ),
      .bullets([
        "**Tasks**: **Done** (completed in Tsunneko or in Reminders; a task marked done and then reopened doesn't count, and marking it Done twice counts once), **Dropped**, **Merged as duplicates**, **Captured** and **Clarified**. **Median days to done** measures the whole time from capture to Done. **Median days in the inbox** and **Median days as a next action** use only finished tasks whose status Tsunneko tracked from capture. They include tasks that spent zero time in either status and leave out time in Waiting and Someday.",
        "**Delays**: **Delayed** adds up **Snoozes**, **Missed appointments** (an appointment reminder still open after its time) and **Missed deadlines** (a real deadline that passed with the task open, also when you finish it late before the app next syncs). It counts events, so a task snoozed twice counts twice, and shows “No data” unless all three have data.",
        "**Daily plan kept** and **Weekly plan kept** show the share of planned tasks you finished that day or week. **Done outside daily plans** and **Done outside weekly plans** count other tasks you finished on days or weeks with a saved plan. Each plan that overlaps the period counts once. Only work finished in the period counts toward it.",
        "**Now picks finished**: each task Now shows counts once a day. The percentages show what you did later that day, overall and by reason. They can overlap: you can snooze a pick and still finish it. Each action counts once per pick, under the first place you took it. **Sent back to Inbox** counts Back to inbox. **Swapped away** counts the pick you left, not the task you chose.",
        "**Neglected projects** counts each time a project fell behind or recovered, and each swap to it. **Total time neglected** adds up time behind within the period, including ongoing gaps. **Average time to recover** uses the full length of gaps that ended in the period, even if they began earlier.",
        "**Inbox**: **Median days to clarify** measures time from capture for all tasks clarified in the period. **Inbox at period end** shows the size the last time the app ran in the period. **Days the inbox was empty** counts a day once if Tsunneko saw the inbox empty, even if it filled up again.",
        "**Goals**: **Goals achieved**, **Goals dropped** and the **Check-ins** answered On track, Slow and Stuck. Above **All stats**, **Goal check-ins** shows each goal’s ratings for the selected period, oldest first. Only goals with check-ins appear. The CSV and MCP **stats** tool count each rating by goal and day without sharing notes. The CSV includes goal names; **stats** uses only goal IDs.",
        "**Rituals**: for each ritual, the times you did it, **Skipped** and **Expired** (the banner ran out with nothing done). Each ritual has at most one outcome a day.",
        "**Estimates**: **Estimate coverage** (the share of tasks done that had an estimate), **Done without an estimate**, **Done in Reminders, estimate unknown** (completed in Reminders before Tsunneko kept estimates with each Done) and **Average estimate range** (maximum minus minimum). With the estimate question on, or when a period has answers, the answers follow for each task size, as shares of Shorter, About right and Longer; periods before answers were recorded show “No data”.",
        "**Calendar**: after each day ends, Tsunneko counts **Commitments** that started that day, **Time in commitments** in hours, known **Travel time** in minutes (including available Maps estimates) and **Events left unmarked**. **Events marked done** and **Events skipped** reflect your latest marks. **Days off** counts a half holiday as half a day. Calendar time off counts as a full day, even if you also marked a holiday. **Appointments done on the scheduled day** counts tasks you finished on their appointment date.",
        "“No data” means nothing was recorded, which is not the same as 0: for example days the Mac was off, or measures added after that period.",
      ]),
      .text(
        "Stats are kept only in Tsunneko. To take them elsewhere, use Settings › Data › **Export Stats as CSV…**."
      ),
    ])

  static let goals = HelpTopic(
    id: .goals, title: "Goals", symbol: "flag",
    blocks: [
      .text(
        "A goal is an outcome you have committed to, with a horizon. Goals keep your projects serving real priorities rather than passing enthusiasms. They are kept only in Tsunneko, never in Reminders or Calendar."
      ),
      .heading("How goals fit GTD"),
      .bullets([
        "GTD looks at your work at several heights. From the ground up: **next actions**, **projects**, **areas**, **goals** for the next year or two, and a **long-term vision**. Tsunneko's horizons follow that: **This year** and **Next two years** are GTD's goals; **Long term** is its vision.",
        "Priorities flow down: a goal is reached through projects, and each project through next actions. A project serves at most one goal, the one it serves most; tasks belong to a goal through their project.",
        "Goals do not change what Now picks. You act on them in the reviews, where you set project shares, order the week with FVP, and activate or park projects.",
      ]),
      .heading("The Goals tab"),
      .bullets([
        "Goals are in the main window only, not in the menu-bar window: click **Goals** at the bottom of the menu, or the window button and then **Goals**.",
        "Active goals grouped by horizon. Each card shows the area, the target year, why it matters, the latest check-in (**On track**, **Slow** or **Stuck**), the projects that serve it and the hours worked on them this week. “No project serves it yet” is orange.",
        "**Add goal…** (top right of the window) opens the goal form; click a card to edit it. **Achieved and dropped** folds closed goals away at the bottom.",
      ]),
      .heading("The goal form"),
      .bullets([
        "**Goal**, **Done when** (what is true when it is achieved) and **Why does this matter to you?** Goals held for your own reasons get more effort than goals you think you should have.",
        "**Obstacle (optional)**: what could get in the way, so you can plan around it.",
        "**Area**, **Target year** and **Horizon**. A target year picks the horizon for you; you can still choose another.",
        "**Projects that serve it**: tick them. Ticking a project that serves another goal moves it to this one.",
        "**Achieved** and **Drop** close the goal; **Make active again** reopens it. Dropping a goal you no longer want is a good outcome, not a failure. Closing a goal unlinks its projects, so you can link them to another goal (in the Annual Review, when you press **Finish review**); **Make active again** doesn't link them back.",
      ]),
      .heading("Goals and other things"),
      .bullets([
        "**Someday**: an idea you are not committed to is a Someday project or a Someday / Maybe item, not a goal. Goals have no someday state. A Someday project can serve a goal, as a possible way to reach it.",
        "**Area**: an area never ends (“stay healthy”); a goal does (“run a half marathon by June”).",
        "**Project**: the how. A goal is achieved when its outcome is true, not when its projects are done.",
        "Upkeep projects, such as fixing the boiler, need not serve a goal.",
      ]),
      .text(
        "**This year** runs until the next Annual Review date (1 January unless changed in Settings › General). The **Goals per area** limit counts active This year and Next two years goals."
      ),
    ])

  static let rituals = HelpTopic(
    id: .rituals, title: "Rituals", symbol: "sunrise",
    blocks: [
      .text(
        "Four rituals keep the system trusted. Their times are in Settings › General. When one is due, a banner shows in the menu with **Start** and **Skip**. It goes away when you finish or skip the ritual, or by itself after 4 hours (daily planning and shutdown), 2 days (Weekly Review) or 2 weeks (Annual Review). You can open any ritual at any time from the main window's **Rituals** tab."
      ),
      .text(
        "Tsunneko sends no notifications itself. **Create ritual reminders** in Settings › General adds a Rituals list to Reminders with one repeating reminder per daily or weekly ritual (the Annual Review has none yet); finishing or skipping a ritual completes that day's reminder."
      ),
      .heading("Daily planning"),
      .bullets([
        "**Missed yesterday or earlier**: appointments not done. **Done** or **Drop**.",
        "**Today's calendar**.",
        "**Order today's tasks**: warnings if you are over a limit, then the tasks available today and a short FVP comparison. The marked task sits in a row and the candidate in a card below it; answer whether you want to do the candidate more than the marked one (**Yes, more**, Y, or **No**, N). An “Order · x of n” bar shows progress and compares the ordered tasks with today's free time. **Use this order** saves it, and Now follows it.",
      ]),
      .heading("Shutdown"),
      .bullets([
        "**Done today**: what you completed.",
        "Anything still on your mind: one per line goes to the inbox when you click **Shut down for today**.",
        "**Waiting for**: what you are waiting on, and from whom.",
      ]),
      .heading("Weekly Review"),
      .text("**This week so far** shows tasks done and how they fit your weekly plan. When you finish the review, Tsunneko saves all next actions in order for next week. If you finish another review this week, the latest plan replaces the earlier one. The duplicate check with Codex starts when the review opens."),
      .steps([
        "**Get clear**: how many items are in the inbox (clarify them from the Inbox pane), duplicates to merge, and tasks whose reminder was deleted or moved away in Reminders, which you can drop.",
        "**Get current**: Waiting For items (**Got it** turns one back into a next action, **Done** completes it), active projects without a next action, projects with availability windows, and limit warnings.",
        "**Goals**: for each This year and Next two years goal, the projects serving it, hours this week and when they were last worked, then a check-in: **On track**, **Slow** or **Stuck**, with an optional note. Check-ins are recorded, because writing progress down helps. A goal with no active project lists its Someday projects with **Activate**. Long-term goals are listed without a check-in. Last, **Active projects that serve no goal**, each with a goal picker, including projects whose goal you achieved or dropped; upkeep is fine there.",
        "**Plan the week**: capacity (planned hours against available hours) and **Start FVP** to order all next actions for the week.",
        "**Get creative**: Someday projects to **Activate**, and Someday / Maybe items to turn into next actions.",
      ]),
      .heading("Annual Review"),
      .text(
        "Once a year, 1 January unless you choose another date in Settings › General. A new year, a birthday or the start of a season is a natural moment for a fresh start. Four steps:"
      ),
      .steps([
        "**Look back**: **Last review year** shows tasks done and goals achieved in the last full year between Annual Review dates. Then you see goals achieved or dropped since the last review and each active goal: **Achieved**, **Keep** or **Drop**. Your answer stays highlighted, and you can change it until you close the review. The goal's projects stay linked while the review is open. **Finish review** unlinks the projects of every achieved or dropped goal; a goal changed back to **Keep** keeps them, and closing the review without **Finish review** leaves every link as it was.",
        "**Reclassify**: goals whose target year now fits another horizon, with **Move to** the suggested one, and This year goals without a target year, which you can move or edit.",
        "**New goals**: your goals by horizon, **Edit…** and **Add goal…**.",
        "**Limits**: goals per area over your limit.",
      ]),
    ])

  static let board = HelpTopic(
    id: .board, title: "Projects board", symbol: "rectangle.split.3x1",
    blocks: [
      .text(
        "A tab of the main window (the window button at the bottom of the menu). One column per active project, the most planned hours first. Each column shows:"
      ),
      .bullets([
        "Its area, and the hours worked this week against its planned hours (its share of the area's weekly hours).",
        "When it was last worked on, and how many of its next actions can be done now.",
        "Its first next actions, dimmed when they can't be done now, or “No next action” in red.",
        "How many of its items are still in the inbox.",
        "Projects being left behind are orange, marked **behind**, and have **Swap to this project**.",
      ]),
    ])

  static let achievements = HelpTopic(
    id: .achievements, title: "Achievements", symbol: "medal",
    blocks: [
      .text(
        "The **Achievements** tab of the main window shows badges for what you have done: rituals, tasks, projects and goals. Each badge is a coin with one guide on it, the same on every tier. Achievements are on unless you turn off **Earn achievements** in Settings › General."
      ),
      .bullets([
        "Most badges have milestones, such as 1, 10, 50 and 150 days of Daily planning. They count everything you have ever done, never days in a row, so a break costs nothing. The coin's rim fills in with each milestone and turns gold at the last one.",
        "A badge you haven't earned yet shows greyed with a lock and how far along you are. Click any coin to see what earns it, each milestone and the date you reached it.",
        "Some badges are surprises. They don't show at all, not even as a locked coin, until you earn one.",
        "Each date is when you actually did the thing that earned it, from Tsunneko's history, never when the app noticed. A badge needs a dated record: history from before the app kept what a badge needs doesn't count, and the badge's details say from when it counts.",
        "Undoing a Done can lower a count, but a badge already earned stays, with its date.",
      ]),
      .heading("What the guide says"),
      .text(
        "When you earn a badge, your guide may mention it the next time you open the menu, in one bubble however many you earned at once. A badge earned by a Done replaces that Done's reaction instead of adding a second bubble. Finishing a ritual, checking in on a goal or closing a goal keeps its own reaction; a new top tier or a surprise is still mentioned. A last milestone gets a warmer remark, which stays on screen for 15 seconds instead of 8. The bubble shows the badge and its title under the remark, and **See achievements** opens the Achievements tab."
      ),
      .bullets([
        "On **Quiet** the guide keeps new badges to itself; they wait for a chattier setting, for up to 7 days (60 for a last milestone). It mentions at most 3 a day.",
        "With the guide **Off**, badges are earned in silence and only show in the tab.",
        "Badges earned before you first opened this version, or while achievements were off, are added with their real dates but never announced.",
      ]),
      .text(
        "Turning **Earn achievements** off hides the tab and stops earning; what you have earned stays. Stats are not affected."
      ),
    ])

  static let guide = HelpTopic(
    id: .guide, title: "The guide", symbol: "cat",
    blocks: [
      .text(
        "Tsunneko is the default guide. Choose another guide in Settings › Guide, or look under Seasonal, where each guide's outfits sit in a submenu named after the guide, for an outfit and matching remarks. You can keep a favourite all year."
      ),
      .text(
        "Your guide speaks in a bubble at the top of the menu and changes expression to match the remark. The guide stays quiet while the menu is closed. Reminders and Calendar still send every alert."
      ),
      .heading("When it speaks"),
      .text(
        "Each time you open the menu it says at most one thing: the most important one that is true right now, in this order:"
      ),
      .steps([
        "A task past its deadline, or an appointment you missed on an earlier day.",
        "A heads-up: a commitment that takes over Now within 15 minutes, a cue reminder whose time came, or a Waiting For item whose follow-up date came.",
        "On the last work day before days off (days that are not work days, holidays or calendar time off), that the days off pause your daily streaks, while a **Daily planning**, **Shutdown** or **A task done** streak in the Stats tab has a run going. The work day itself still counts, and the **Weekly Review** streak isn't paused by ordinary days off. Once that day.",
        "A welcome back, when you have not opened the menu for 3 days or more. Once a day.",
        "A ritual that is due: Daily planning, Shutdown, Weekly Review or Annual Review. It reminds you once, and once more halfway before the banner goes away.",
        "A limit you have gone over (Settings › Limits), or a week planned above 85% of its capacity.",
        "A full inbox: 10 items or more, or an oldest item older than 3 days (Settings › Guide).",
        "A project waiting for you that the pick did not serve. Work projects only during work hours.",
        "A recap of last week: how many tasks you did and whether that beat the week before. Once a week, on a work day.",
        "A free gap of 45 minutes or more that the pick fits.",
        "During work hours, 3 hours with nothing done, or the same task snoozed 3 times this week.",
        "After work hours end on a work day, a goodbye, unless it already reminded you of Shutdown today.",
      ]),
      .text(
        "When you click **Done** on Now or Today it may also react, at most once every 10 minutes, and always on your 3rd and 5th task of the day. It says something extra, and skips the 10-minute wait, when that Done reaches a total of 10, 25, 50, 100, 250, 500, 1000, 2500 or 5000 tasks; a streak of 3, 5, 10, 20, 30, 50 or 100 days in the Stats tab's **A task done** run (with its safety net, healing and days off); your best week so far (10 tasks or more); or your best day so far (5 tasks or more). Each total and streak is remarked on once; a best week or day at most once a day."
      ),
      .heading("When it reacts to what you do"),
      .text(
        "Besides Done, the guide may react right after these actions. Each has its own wait, and a reaction speaks only if the menu is open: when you did it in another window, it waits and speaks the next time you open the menu, if that is within 2 hours."
      ),
      .bullets([
        "You finish or skip a ritual: once per ritual a day. Finishing Shutdown also keeps the goodbye quiet.",
        "You mark a goal Achieved or Dropped: once per goal a day.",
        "You check in on a goal: at most once every 30 minutes, so a Weekly Review that checks in several goals says one thing.",
        "You clarify the last item of an inbox that held 5 or more: once a day.",
        "You click **Swap to this project**: once per project a day.",
        "You drop a task that is 14 days old or more: at most once an hour. Younger tasks drop in silence.",
        "You earn a badge, wherever you did it: it waits for your next opening, and comes before everything but a heads-up. See *Achievements*.",
      ]),
      .heading("When it stays quiet"),
      .bullets([
        "Until you finish setup, apart from reacting to **Done**.",
        "While a commitment has taken over Now, except for heads-ups.",
        "After it has spoken: each kind of remark waits before it comes back (once a day for a missed deadline or a limit, 4 hours and 5 more items for the inbox, and so on).",
        "Above 6 remarks an hour or 15 a day on **Normal** (twice that on **Chatty**). **Quiet** only reacts to **Done**, including its milestones.",
        "On the screen that already deals with it: no inbox remarks on the Inbox pane, none about a ritual while its window is open.",
        "While it speaks, the guide's picture bobs gently; with Reduce Motion on in System Settings › Accessibility › Display, it stays still. **Not today** on a bubble keeps that kind of remark quiet until tomorrow. The bubble goes away by itself after 8 seconds, or 15 for a warmer remark about a last milestone. A bubble about a badge also has **See achievements**, which opens the Achievements tab.",
        "It does not repeat a line within a week while it has others that fit. Each remark is picked at random from the guide's own lines and the lines every guide shares.",
      ]),
      .text("Turn it off in Settings › Guide."),
    ])

  static let settings = HelpTopic(
    id: .settings, title: "Settings", symbol: "gearshape",
    blocks: [
      .bullets([
        byBuild(
          personal:
            "**General**: **Menu bar** (**Show countdown in the menu bar**, off by default, and **Start counting down** 15, 30, 60 or 120 min before a commitment, **Show the Now task in the menu bar**, on by default, and **Hide the title when the menu bar is full**, off by default, which needs Accessibility permission); work days (in the order your Mac starts the week) and hours; ritual times, the Weekly Review day and the **Annual Review** date (month and day; goals' This year ends there); the Codex model for estimates and duplicates and **Ask how long a task took after Done**; **Earn achievements** (on by default; see *Achievements*); **Create ritual reminders**; and which calendars can take over the Now view (none selected means all).",
          store:
            "**General**: **Menu bar** (**Show countdown in the menu bar**, off by default, and **Start counting down** 15, 30, 60 or 120 min before a commitment, **Show the Now task in the menu bar**, on by default, and **Hide the title when the menu bar is full**, off by default, which needs Accessibility permission); work days (in the order your Mac starts the week) and hours; ritual times, the Weekly Review day and the **Annual Review** date (month and day; goals' This year ends there); **Ask how long a task took after Done**; **Earn achievements** (on by default; see *Achievements*); **Create ritual reminders**; and which calendars can take over the Now view (none selected means all)."
        ),
        "**Areas & projects**: the same areas editor as in setup, plus each project's share of its area's hours (in percent), the goal it serves (**No goal** or one active goal; closing a goal sets its projects to **No goal**) and its status (Active, Someday, Done), adding a project, and the share new projects start with (10% unless you change it; onboarding uses it too).",
        "**Lists**: the same list-role editor as in setup. Each change applies at once: a snapshot is saved, the list's role is stored, and a sync runs. A new project waits for its area and **Create project**. Below it, **Check for unused lists every 15 days** (on by default) flags your lists with nothing left to do; see *Reminders and Calendar*.",
        "**Guide**: which guide speaks, grouped by theme, or **Off**, with the chosen guide's picture and how it talks; **How much it talks** (Quiet, Normal or Chatty; Normal unless you change it), and when the inbox counts as too full (10 items, or an oldest item older than 3 days, unless you change them).",
        "**Limits**: how many goals per area (This year and Next two years only), active work and personal projects, and tasks in today's plan you aim for, each with its reason and source. Going over shows a warning; nothing is blocked.",
        "**Snapshots**: reminder snapshots and **Restore missing…**. See *Reminders and Calendar*.",
        byBuild(
          personal:
            "**Data**: why your tasks are reminders, where the data lives, **Export Stats as CSV…**, **Rebuild stats** and the fake data tools in development builds.",
          store:
            "**Data**: why your tasks are reminders, where the data lives, **Export Stats as CSV…**, **Rebuild stats**, the fake data tools in development builds, and **Import from an earlier version…**, which copies the areas, projects, goals, history, snapshots and settings of the Tsunneko built outside the Mac App Store. Quit that copy first, then choose its data folder (Application Support › TaskPriority). It keeps its own copy, Reminders and Calendar are not changed, and Tsunneko restarts with the imported data. A first setup offers the same import above the areas."
        ),
      ]),
      .text(
        "Not editable in the app yet: project availability windows and the number of tasks per project in Today (3)."
      ),
    ])

  static let data = HelpTopic(
    id: .data, title: "Reminders and Calendar", symbol: "externaldrive",
    blocks: [
      .heading("What Tsunneko changes"),
      .bullets([
        "**Calendar: nothing.** It only reads events. Done, skip and event classifications are stored in Tsunneko.",
        "**Reminders**: it creates reminders when you clarify, in lists of its own: one per area and project you use, plus Waiting For and Someday / Maybe, all named “… · Tsunneko” and created the first time they are needed, and Rituals when you ask for it. Lists it made when it was still called task-priority keep their “… · task-priority” names and work the same. It moves reminders only between its own lists, and completes them. It never deletes a reminder.",
        "**Your lists stay yours.** Giving a list a role means Tsunneko reads its reminders; it never moves them out or adds new ones to it. Lists Tsunneko made before 8 December 2026 count as yours.",
        "Everything else lives in a database in `~/Library/Application Support/TaskPriority/`.",
      ]),
      .heading("Changes made in Reminders"),
      .bullets([
        "Only lists with a role are read. Other lists are left alone.",
        "New reminders in those lists arrive in the inbox. Edits and completions are picked up.",
        "Un-completing a reminder in Reminders brings a done or dropped task back as a next action (to the inbox if it was never clarified), so a drop can always be undone there.",
        "A date set on a reminder in Reminders is read as “available from”: with a time it becomes the task's time, without one its Not before date. It never becomes a deadline; real deadlines come only from `due` when you capture or **Real deadline (rare)** when you clarify.",
        "A repeating reminder is a routine: it is hidden until its date, then competes like any task. **Done** completes it, Reminders moves it to its next date, and the next sync hides it again until then. The repeat itself is set in Reminders. Completing it in Reminders instead counts as done in Tsunneko too. **Drop** on a routine asks: **Skip this time** completes this occurrence and it comes back on its next date; **Stop repeating** removes the repeat in Reminders and completes the reminder, without deleting it.",
        "Moving a reminder into another list with a role applies that role: a project or area list sets its project or area, a Someday / Maybe or Waiting For list its status. A reminder that stays in its list keeps what you set in Tsunneko.",
        "A reminder deleted or moved to a list without a role is not deleted in Tsunneko: it is hidden and listed in the Weekly Review, where you can drop it.",
      ]),
      .heading("Lists with nothing left to do"),
      .text(
        "Every 15 days Tsunneko looks for your own lists that have no open reminders (its own lists and Rituals are skipped). It shows a notice, and lists them in Settings › Lists with their completed reminders. **Keep** stops it asking about that list. **Delete empty list…** appears only for a list with no reminders at all, and asks first. A list with completed reminders is never deleted by Tsunneko. Turn the check off with **Check for unused lists every 15 days**; **Check now** runs it at once."
      ),
      .heading("Leaving Tsunneko"),
      .text(
        "Quit the app and remove it. To clean up Reminders, delete or rename its “… · Tsunneko” lists (and older “… · task-priority” ones) yourself; your own lists need nothing. What that loses:"
      ),
      .bullets([
        "**Reminders in its lists, open and completed.** Deleting a list in Reminders deletes everything in it, including completed reminders that show past work. Rename a list instead to keep them.",
        "**What only Tsunneko knew**, kept in its database: areas, projects and their shares, estimates, Not before dates, snoozes, waiting-for details, the plan order, calendar classifications and done or skipped marks.",
        "**History**: time logged, swaps, the ritual log and the stats built from them. Export the stats first with Settings › Data › **Export Stats as CSV…** to keep them.",
        "**List roles**: which list stood for which area or project is not stored in Reminders.",
      ]),
      .text(
        "The database stays in `~/Library/Application Support/TaskPriority/` until you delete that folder."
      ),
      .heading("Rebuilding and exporting stats"),
      .text(
        "If the numbers look wrong, choose Settings › Data › **Rebuild stats**. Tsunneko recalculates every period from your saved history and samples without changing either. It does this automatically when the first day of the week or your Annual Review date changes."
      ),
      .text(
        "Settings › Data › **Export Stats as CSV…** saves every day, week, month and Annual Review year as a CSV file, one row per number, for Numbers, Excel or a script. It holds totals only, never task titles. The columns are period, start, end, metric, group (all, area, project or goal), group id, group name, value, unit, partial and `data_start`. An empty value means no data for that period. Partial is true if the period is still under way or tracking began partway through it. `data_start` gives the first day of tracking for that measure (YYYY-MM-DD), or stays blank if tracking hasn't started. Later versions only add columns at the end and never rename a metric, so older files and scripts keep working."
      ),
      .heading("Snapshots"),
      .text(
        "Before the first sync and before setup applies its changes, Tsunneko saves a JSON snapshot of every reminder; the last 10 are kept. Settings › Snapshots › **Restore missing…** recreates reminders deleted since a snapshot, without touching existing ones, and shows what it restored. Repeating reminders come back with their repeat rule; the summary lists any whose rule couldn't be read or that have no due date, which come back without it."
      ),
    ])

  static let intelligence = HelpTopic(
    id: .intelligence, title: "Estimates and duplicates", symbol: "sparkles",
    blocks: [
      .bullets(
        [
          byBuild(
            personal:
              "**Estimates** are ranges in minutes: min, likely and max. When you clarify a task with no estimate, Codex suggests one in the background. Only the likely value is used, for time worked and capacity.",
            store:
              "**Estimates** are ranges in minutes: min, likely and max, which you enter when you clarify a task. Only the likely value is used, for time worked and capacity."
          ),
          byBuild(
            personal:
              "**Duplicates**: Apple's on-device model flags likely duplicates when you capture, if it is available on this Mac. Codex checks the whole inbox and next actions when you click **Find duplicates** and when the Weekly Review opens.",
            store:
              "**Duplicates**: Apple's on-device model flags likely duplicates when you capture, if it is available on this Mac. Nothing leaves your Mac."
          ),
        ]
          + personalOnly([
            "Codex runs as `codex exec` with your own ChatGPT sign-in, using the model chosen in Settings › General (Sol or Terra, low effort). Task titles are sent to OpenAI under your plan.",
            "Without Codex installed or signed in, the app says so and carries on without estimates or the duplicate batch.",
          ]))
    ])

  static let mcp = HelpTopic(
    id: .mcp, title: byBuild(personal: "Codex and MCP", store: "MCP"), symbol: "terminal",
    blocks: [
      .text(
        "The app includes `tp-mcp`, an MCP server for Codex and the ChatGPT desktop app, with the tools capture, now, today, complete, snooze, status, list, clarify, goals and stats. **goals** is read-only: it gives each goal with its horizon, why it matters, the projects serving it, this week's hours and the latest check-in. **stats** is read-only too: the Stats tab's numbers for a week, month or year, with the same comparison, and no task titles. It has no bulk or destructive tools. It talks to the running app, and starts it if needed."
      ),
      .text(
        byBuild(
          personal:
            "Register it in `~/.codex/config.toml` as described in the project's README, with the path `/Applications/Tsunneko.app/Contents/MacOS/tp-mcp` (a registration made for `TaskPriority.app` needs this new path), then start a new session and ask, for example, “what should I do now in Tsunneko?”.",
          store:
            "Add `/Applications/Tsunneko.app/Contents/MacOS/tp-mcp` as a stdio MCP server in your MCP client, such as Codex or the ChatGPT desktop app, then start a new session and ask, for example, “what should I do now in Tsunneko?”. The client and the AI service behind it receive what the tools return; see *Privacy policy*."
        )
      ),
    ])
}

// MARK: Glossary

extension HelpTopic {
  static let glossary = HelpTopic(
    id: .glossary, title: "Glossary", symbol: "character.book.closed",
    blocks: [
      .term(
        "Area",
        "A part of your life your time goes to, such as Work, Personal or Free time. Each has a kind (work, personal or free time) and planned hours per week. Work must keep at least one area."
      ),
      .term(
        "Project",
        "Something you want done that takes more than one action. It belongs to an area, gets its own Tsunneko list in Reminders for new tasks, can read from one of your lists, has a share of the area's weekly hours, a status (Active, Someday or Done), and may serve one goal."
      ),
      .term(
        "Goal",
        "An outcome you have committed to, with a Done when, a reason, an area and a horizon. Projects serve it. Active, Achieved or Dropped; no someday state. Kept only in Tsunneko."
      ),
      .term(
        "Achievement",
        "A badge for something you did, shown in the main window's Achievements tab with the date you earned it. Many have milestones (tiers); some are surprises that stay hidden until earned. Earned badges never expire."
      ),
      .term(
        "Guide",
        "The mascot who comments on deadlines, rituals, limits, a full inbox and tasks you finish while the menu is open. Choose a guide or turn it off in Settings › Guide."
      ),
      .term(
        "Main window",
        "The resizable window opened with the window button at the bottom of the menu. It holds Goals, the Projects board, Someday, Rituals and Stats; the menu-bar window keeps Now, Today and Inbox."
      ),
      .term(
        "Highlights",
        "The top of the Stats tab: up to three cards for what stood out in the period, what you finished first and things to watch after."
      ),
      .term(
        "Streak",
        "Days (or weeks, for the Weekly Review) in a row you kept a habit, on the Stats tab. Missing a day ends a run without losing your best run."
      ),
      .term(
        "Safety net",
        "One missed day a week (one missed Weekly Review a month) that does not end a streak."
      ),
      .term(
        "Healed",
        "A missed day joined back into a streak by keeping the habit three days in a row afterwards (two weeks for the Weekly Review)."
      ),
      .term(
        "Paused",
        "A day off, holiday or calendar time off: it neither adds to a daily streak nor ends it. The Weekly Review streak pauses only for a whole week off."
      ),
      .term(
        "Horizon",
        "When a goal should be reached: This year (until the next Annual Review), Next two years, or Long term. From GTD's horizons of focus."
      ),
      .term(
        "Check-in",
        "A recorded On track, Slow or Stuck, with an optional note, for a goal in the Weekly Review. The Goals tab shows the latest."
      ),
      .term(
        "Share",
        "The part of an area's weekly hours a project should get. A 20% share of a 10-hour area plans 2 hours a week for the project."
      ),
      .term(
        "Single action",
        "A next action that belongs to an area but no project. New ones go into the area's own Tsunneko list."
      ),
      .term(
        "Inbox",
        "Where everything you capture waits until you clarify it. It is kept only in Tsunneko, not in Reminders."
      ),
      .term(
        "Capture", "Writing something down quickly so it leaves your head. It goes to the inbox."),
      .term(
        "Clarify",
        "Deciding what an inbox item is: a next action, something you wait for, someday, done in two minutes, or dropped."
      ),
      .term(
        "Next action",
        "The very next physical thing to do, written starting with a verb, such as “Email Ana the draft”. Only next actions can be picked in Now."
      ),
      .term(
        "Waiting For",
        "Something someone else has to do before you can go on. New ones go into Tsunneko's Waiting For list; Tsunneko keeps who you are waiting for."
      ),
      .term(
        "Someday / Maybe",
        "Ideas you might do later. New ones go into Tsunneko's Someday / Maybe list; they are looked at in the Weekly Review. Someday projects are projects with that status."
      ),
      .term(
        "Drop",
        "Letting something go. The reminder is completed and the task marked dropped; nothing is deleted. Un-completing the reminder in Reminders brings it back."
      ),
      .term(
        "Not before",
        "A date before which a task is hidden. It is not a deadline: the task can wait as long as it needs after that. A date without a time on a reminder becomes its Not before."
      ),
      .term(
        "Real deadline",
        "A date something truly must be done by. Use it rarely: fake deadlines make tasks look urgent when they are not. A task can have a deadline and a Not before date."
      ),
      .term(
        "Routine",
        "A repeating reminder. It is hidden until its date, then competes like any task; after **Done**, Reminders moves it to its next date and it hides until then. **Drop** asks whether to skip this time or stop repeating."
      ),
      .term(
        "Cue",
        "A task with a time of day that is hidden until then and goes first for the hour after it. It never counts as missed."
      ),
      .term(
        "Appointment",
        "A task with a time of day that behaves like a calendar event: it takes over Now and shows in Today's calendar. If it isn't done that day, it shows as missed."
      ),
      .term(
        "Missed",
        "An appointment from an earlier day that was not done. It stays until you mark it done or drop it; it is never moved to another day for you."
      ),
      .term(
        "Snooze",
        "Hiding the current task for a while, with an optional ready-to-resume note about where you were."
      ),
      .term(
        "Ready-to-resume note",
        "A short note on where you stopped, shown when the task comes back, so getting back into it is quicker."
      ),
      .term(
        "Commitment",
        "A timed calendar event, or an appointment reminder, that takes over the Now view."
      ),
      .term(
        "Takeover",
        "When a commitment replaces the task in Now: from its start minus travel time (when it is time to leave) until it ends. For the 10 minutes before, the countdown under the task turns amber (the heads-up)."
      ),
      .term(
        "Heads-up",
        "The 10 minutes before it is time to leave for the next commitment, when the countdown under the task in Now turns amber."
      ),
      .term(
        "Travel time",
        byBuild(
          personal:
            "How long it takes to get to an event: Calendar's own travel time when set, or an Apple Maps estimate for events with a location in the next 6 hours.",
          store:
            "How long it takes to get to an event: an Apple Maps estimate for events with a location in the next 6 hours."
        )
      ),
      .term(
        "Event classification",
        "What a repeating or all-day event is: time off / holiday, birthday, anniversary, busy, info only or ignore. Stored only in Tsunneko; set during setup."
      ),
      .term(
        "Day off",
        "A day with an all-day event classified as time off, or an all-day busy event in a calendar that takes over Now. Work tasks are not picked that day."
      ),
      .term(
        "Work hours",
        "The days and times set in Settings. During them work tasks come first; outside them personal and free-time tasks do."
      ),
      .term(
        "Plan order",
        "The order tasks are picked in: the order you set with FVP, then the nearest real deadline, then the oldest."
      ),
      .term(
        "FVP (Final Version Perfected)",
        "Mark Forster's way to order a list by comparing two items at a time: the first is marked, and for each next one you say whether you want to do it more than the last marked one."
      ),
      .term(
        "Left behind (behind)",
        "A project with a next action that was last worked on 3 or more working days ago, or has had less than half of the hours its share plans so far this week (once that is at least an hour). It gets the next pick in its tier, and is marked behind in Now, Today and on the board. Not the same as Waiting For."
      ),
      .term(
        "Swap to this project", "Making a left-behind project's next task the first in your plan."),
      .term(
        "Estimate",
        "How long a task takes, as min, likely and max minutes. The likely value counts as time worked when you complete the task."
      ),
      .term(
        "Capacity",
        "Your work hours this week minus busy calendar time, against the likely estimates of your next actions. Over 85% is amber, over 100% red."
      ),
      .term(
        "Limits",
        "How many goals per area, active projects and tasks in today's plan you aim for. Going over shows a warning; nothing is blocked."
      ),
      .term(
        "Availability window",
        "When a project can be worked on: weekly times or a date range. Outside it the project's tasks are not picked. Not editable in the app yet."
      ),
      .term(
        "Rituals",
        "Daily planning, shutdown, the Weekly Review and the Annual Review: short routines that keep the lists trusted."
      ),
      .term(
        "Annual Review",
        "A yearly ritual, 1 January unless changed in Settings: close or drop goals, move them to the horizon their target year now fits, and add new ones."
      ),
      .term(
        "List role",
        "What one of your Reminders lists is for Tsunneko: an area, a project, Someday / Maybe, Someday projects, Waiting For or Rituals. Tsunneko reads lists with a role and ignores the rest; it never adds new tasks to them."
      ),
      .term(
        "Tsunneko list",
        "A Reminders list Tsunneko created for new tasks, named “… · Tsunneko” (“… · task-priority” if made before the app was renamed): one per area and project you use, plus Waiting For and Someday / Maybe."
      ),
      .term(
        "Unused list",
        "One of your lists with no open reminders, flagged every 15 days for you to keep or, if completely empty, delete."
      ),
      .term(
        "Orphan",
        "A task whose reminder was deleted or moved to a list without a role. It is hidden, not deleted, and listed in the Weekly Review."
      ),
      .term(
        "Snapshot",
        "A JSON copy of every reminder, saved before the first sync and before setup applies, used to restore deleted reminders."
      ),
      .term(
        "Fake data",
        "The sample Reminders and Calendar that development builds use instead of yours, shown by an orange badge."
      ),
    ])
}

// MARK: Privacy policy (Mac App Store build)

#if APP_STORE
  extension HelpTopic {
    /// The privacy policy that guideline 5.1.1(i) asks for inside the app. The same text goes
    /// on the web page linked from App Store Connect. Keep both in step with what the app does.
    static let privacy = HelpTopic(
      id: .privacy, title: "Privacy policy", symbol: "hand.raised",
      blocks: [
        .text(
          "Tsunneko is made by Aracon Software SLU. This policy covers the Mac App Store version of the app."
        ),
        .heading("What Tsunneko reads"),
        .bullets([
          "**Reminders and Calendar**, with your permission, to keep your tasks in Reminders and plan around your commitments. Tsunneko creates and completes reminders in its own lists and never changes calendar events.",
          "**Your location**, if you allow it, only to estimate travel time to upcoming events that have a location.",
        ]),
        .heading("Where your data stays"),
        .bullets([
          "Everything Tsunneko keeps (areas, projects, goals, estimates, snoozes, history and snapshots of your reminders) is stored on this Mac, in the app's own folders. Tsunneko has no account, no server, no analytics and no advertising, and it does not track you.",
          "Travel estimates ask Apple Maps for a route from your location to the event's location. Apple handles that request under its own privacy policy.",
          "Duplicate checks use Apple's on-device model, which runs on this Mac.",
          "If you connect an MCP client, such as Codex or the ChatGPT desktop app, Tsunneko answers its tool calls with the tasks, events and goals they ask for. That client, and the AI service behind it, then handle that data under their own terms. Tsunneko never connects to one by itself.",
        ]),
        .heading("How long it is kept, and how to delete it"),
        .bullets([
          "Data stays until you delete it. Tsunneko keeps the last 10 snapshots of your reminders and removes older ones.",
          "To delete everything Tsunneko stored, quit it, delete the app, and delete the folders in ~/Library/Containers and ~/Library/Group Containers whose names contain dev.pvillega.taskpriority. Your reminders and events stay in Reminders and Calendar.",
          "To withdraw a permission, turn off Tsunneko under Reminders, Calendars or Location Services in System Settings › Privacy & Security.",
        ]),
        .heading("Questions"),
        .text(
          "Contact Aracon Software SLU through the support link on Tsunneko's App Store page."
        ),
      ])
  }
#endif
