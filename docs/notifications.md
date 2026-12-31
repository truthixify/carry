# Alarms, notifications and reminders

**Required product behavior · All delivery paths need platform verification**

[Carry specification](spec.md) · [Platform requirements](platforms.md)

A student sets a 6:30 a.m. wake-up alarm on her iPhone, schedules a reading block from the website and uses her iPad in class. She wants the phone to wake her, a quiet reminder on the iPad before class and a single record of what she completed. Carry must separate the event, its delivery to each device and the user’s response.

## Alert classes

| Class | Trigger and timing | Delivery and actions |
| --- | --- | --- |
| Wake-up and one-off alarms | Owner chooses device, days, time, label, sound where available and snooze duration. | Authorized native alarm on the selected device. Stop, snooze, skip next or edit series. A separate choice opens the morning plan. |
| Morning and evening brief | Opt-in local time, days and selected spaces. | One digest with next commitment, priorities or unfinished work. Open Today, postpone or skip. An outdated brief displays its last update time. |
| To-dos and recurring routines | One-off date or recurring rule, due time, per-item lead times and overdue policy. | Local reminders on selected devices. Open, complete, snooze, move this occurrence or edit future occurrences. |
| Calendar and scheduling | Session start, upcoming class or meeting, revised time, overlap or missed block. | Open schedule, join the focus block, accept or decline a proposed move. Cancel the old alert when a change is confirmed. |
| Deadlines and exams | User-selected advance warnings, due time, at risk or overdue. | Open the affected brief and remaining work. Plan, reschedule a study session or mute future warnings for this item. Moving a reminder leaves the deadline intact. |
| Pomodoro and focus | Start cue, work interval end, short or long break end and next interval. | Local timer on the active device. Pause, resume, extend, skip a break or end. Ending time never marks the work complete. |
| Practice and learning | A review becomes due, practice is ready, a missed concept needs another attempt or a lecture has been processed. | Group by course. Start a short review, postpone or open the original explanation. |
| Offline preparation | A scheduled departure approaches, a pack finishes or a required file is missing or stale. | Open the local checklist, retry or shrink the pack. Only the client that checked its files can report local readiness. |
| Sync and source changes | An edit needs review, a cited passage changed or an upload needs intervention. | One actionable entry per affected revision. Compare, keep both, retry or defer. Ordinary successful saves stay in the workspace. |
| Agent jobs and tools | Transcription, import, export, a tool preview or a scheduled job completes or fails. | Show progress in activity. Notify for requested results or a decision. Inspect output, accept, reject or retry inside the app. |
| Questions and interruption handling | A guest submits an unresolved question or a group of requests reaches a scheduled break. | Hold routine requests during focus. Batch similar questions. The owner reviews the source and recipients before replying. |
| Account and access | New device, revoked session, connector needs reconnection or an export is ready. | Discreet account notice and authenticated settings destination. Do not expose files, codes, detailed transcripts or private questions in the payload. |

## Settings and permission flows

- **Account defaults.** Notification center, unread badge, individual categories, immediate or digest delivery, preferred devices, quiet hours by weekday, timezone, reminder lead times, snooze choices and lock-screen privacy. Start with private previews and no unsolicited engagement prompts.
- **Overrides.** Each space can mute or group routine activity. An individual task can specify one or more lead times. A selected wake alarm can ring during Carry quiet hours when the owner explicitly chooses it. Respect system settings and show the effective behavior before saving.
- **Device settings.** Show the device name, OS capabilities, current permission status, allowed categories and last confirmed schedule. Provide a test notification, a separate alarm test and the route to system settings. Distinguish settings saved to the account from permission on this device.
- **Ask in context.** Explain the benefit when a person first requests an alert. A refusal preserves the plan and the in-app entry. Never loop a permission prompt. Refresh state after settings changes, foregrounding, sign-in and app upgrades.
- **Sound and attention.** Offer supported sound, vibration and visual choices, quiet delivery, badges and accessible equivalents. Respect the OS, Focus modes, battery restrictions and notification channels. Avoid promising a bypass of silent mode, Do Not Disturb or a platform restriction.
- **Quiet hours and active focus.** Hold routine notices for the next allowed window, coalesce related updates and discard expired prompts. Show an upcoming deadline that falls inside a muted window before scheduling. Let the user explicitly choose an earlier reminder. Keep the user’s own running timer and deliberately armed alarm separate from routine digests.

### Notification center

Today shows the next alert and a route to history. The inbox groups Today, Earlier and Needs action, with filters by space and type, read state, mark all read, archive, mute and direct navigation. Opening a notification should land at its exact task, source, timer or conflict after authentication. If the target was removed, show its availability and a safe route back. A stale invitation never grants access.

Reading, dismissing, clearing a badge, stopping an alarm, snoozing and completing a task are different actions. Only completion closes the task. Stopping a wake alarm clears that occurrence. Dismissing an OS banner does not imply Carry received an interaction. Show unresolved issues in Review even if a banner was dismissed.

## Device delivery

| Surface | Required path | Failure behavior |
| --- | --- | --- |
| iPhone and iPad | Use [AlarmKit](https://developer.apple.com/documentation/alarmkit) for authorized alarms and timers on supported iOS and iPadOS 26+ devices. Use [UserNotifications](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app) for local reminders and [APNs](https://developer.apple.com/documentation/usernotifications/registering-your-app-with-apns) for server events. Register actions and review each device separately. | If AlarmKit is unavailable or denied, label the alarm unavailable. Offer a clearly labelled reminder or instructions to use the system Clock. Only show an armed alarm after native scheduling succeeds. |
| Web | A persistent inbox and in-app cues in every supported browser. Offer opt-in [Web Push](https://developer.mozilla.org/en-US/docs/Web/API/Push_API) through a service worker on supported secure origins. Handle [Apple Home Screen web app requirements](https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/). | A browser may request a wake alarm on a linked native device. Show “Waiting for iPhone” until that device confirms. Browser-only users can use reminders. A tab timer cannot guarantee a wake-up. |
| Watch | Respect user-controlled [Apple Watch mirroring](https://support.apple.com/en-us/108369). Offer supported quick actions and redact private previews. | Avoid duplicate standalone pushes. Show completed actions on the paired app when available. A watch-only client remains a separate future release. |

A Sprite can prepare a summary, update the shared schedule and dispatch a remote event. A previously scheduled local reminder must work without an active connection. Remote push can arrive late or fail. Keep a durable event history and check it again when a client resumes.

## Scheduling rules

1. **Identity.** Give each schedule a stable ID. Each occurrence has its own ID, effective time, time-zone policy, source revision and expiry. Associate every device request with that occurrence, its channel and its schedule version. Separate deliberate lead times from duplicates.
2. **Local time.** Ask whether a schedule follows the traveler’s local wall time or stays anchored to the original timezone. Default a recurring wake-up to local time and a fixed deadline to its declared zone. Preview the next occurrences and the zone explicitly. For a missing clock time propose the next valid time and show the adjustment. For a repeated hour choose a single occurrence and show which one.
3. **Confirmed schedule.** Keep the durable recurrence rule and a rolling set of future occurrences, within actual device limits. Reconcile on change, resume and available background opportunities. Show the next confirmed alert and any gap. An unscheduled remote request remains pending.
4. **Routes.** Choose one ringing device by default. Offer additional devices explicitly. Do not send a second routine push to a device already responsible for the local alert. A timer belongs to its initiating device until an acknowledged transfer.
5. **Changes.** An edit to one occurrence preserves the remaining series. Editing future occurrences cancels superseded pending requests wherever reachable. Update the device’s scheduled identifiers and reconcile stale callbacks on return.
6. **Offline actions.** Persist local snooze, stop and completion before updating the visible status. Acknowledge each action once on reconnect. A completed or cancelled occurrence takes precedence over a stale snooze. Preserve an unresolved scheduling conflict for review.
7. **Missed time.** Do not replay every missed alarm or break after reboot, sleep or an outage. Show the elapsed state and a single relevant catch-up entry. Never automatically complete missed work.
8. **Delivery evidence.** Separate planned, accepted by device, submitted to provider, observed by user, acted on, cancelled and expired. Never equate provider acceptance with a displayed banner or heard alarm. Disconnected devices may still ring before receiving a cancellation. Warn the user where this matters.

## Failure and privacy checks

Rotate or remove delivery registrations when the platform changes them. On sign-out, cancel account-bound local schedules and remove subscriptions on that client. On remote revocation stop future dispatch immediately and reconcile cached requests when reachable. Never promise immediate erasure on an offline device. Keep local preview text safe even if a stale reminder fires.

Test foreground, background, locked, normal process termination, explicit force-stop where applicable, reboot, power-saving settings, connectivity loss, mute, permission revocation, account change, daylight-saving transitions, delayed push and duplicate delivery. Record the actual platform behavior and the recovery path. Do not infer success from a timer in an open browser.
