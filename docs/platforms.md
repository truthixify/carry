# Carry application requirements

[Product specification](spec.md) · [Alarms and notifications](notifications.md) · [Development builds](development.md) · [Fictional preview](preview.md)

**Target product.** Carry ships as an installed iPhone app, an installed iPadOS app with a dedicated tablet workspace, and an authenticated browser workspace. Each client can create original work, manage a real account and resume work independently. Sharing an account keeps them in sync.

These are release requirements. Current development builds cover account access, notes, a dedicated Apple handwriting page and early synchronization. The development guide separates installed builds, simulations and hardware evidence.

## Common product contract

A person can start with a blank account, create a real project and finish the task on the same device. Moving to another device is a choice. The application must never require preloaded coursework, a second browser, a phone pairing code or an active companion computer for ordinary use.

| Area | Required everyday behavior |
| --- | --- |
| Identity | Sign up, verify, authenticate, recover, view connected devices, revoke, sign out, export personal data and request account deletion. Changing accounts must isolate files, drafts, history and alerts. |
| Today | See priorities, agenda, unread alerts, available time and the current task. Start a short action or a focus block. Review what changed and replan. |
| Spaces | Create, pin, rename, duplicate, archive, search, restore and remove projects. Organize documents, folders, links, deadlines, questions and generated tools. |
| Editor | Compose rich text, headings, lists, tables, links and attachments. Annotate, cite, undo, restore earlier work and compare revisions. Preserve ink when another device edits text. |
| Capture | Type, import files and photos, record a permitted clip, transcribe, correct and file it. Capture into an inbox before choosing a project. Continue with text if permissions are denied. |
| Calendar | Plan by day, week and month. Set deadlines, create recurring commitments, edit one occurrence, choose a time zone and see the effect of a missed block. |
| Notifications | Manage alarms, reminders, digests, alert actions, notification center, category settings, privacy and effective delivery status. See the [delivery contract](notifications.md). |
| Focus | Run a Pomodoro cycle, custom block or open session. Transfer, pause, extend or finish. Review queued questions and save the next step. |
| Library and study | Search original materials, compare related notes, mark lecture confusion, replay explanations and complete source-backed practice. |
| Tools | Turn notes into editable controls, inspect formulas and history, test a rule against a copy, approve it, undo it and export the records. |
| Offline work | Prepare a task within a data budget, verify files locally, capture offline, reopen after closure, resume transfers and review changed sources. |
| Review | Keep task completion, source changes, conflicting edits, unread alerts and agent decisions distinct. Show the evidence and the result of each decision. |
| Settings | Control language, time zone, notifications, downloads, connected services, guest access, accessibility, memory, recordings and data retention. |

Every area needs an empty state, working content, a visible pending state, recovery from a service failure, a lost-permission path and a usable result after relaunch. Deep links restore the selected item after an access check. A destroyed or inaccessible target gives a safe recovery route.

## iPhone

The proposed Apple client uses Swift and SwiftUI with native services for input, capture, storage, files and alerts. Main navigation and editing run on the device. A website embedded as the application shell does not meet the requirement.

- **One-handed use.** Today, Spaces, Capture and Review stay reachable. A person can open search and settings, return to the exact editor position, inspect a source in a sheet and resolve a conflict on the phone.
- **Capture in the moment.** Import from Files, Photos, camera and the system share sheet. Record, pause, play, keep or delete an audio answer. Recover on lock, an incoming call, a route change, revoked permission or interrupted upload.
- **Local work.** Keep drafts, attachments, pending actions, timer state, offline packs and confirmed alert requests in device storage. A network error never clears an edit. Show whether a change is local, transferring, accepted or needs review.
- **Accessible daily use.** Support VoiceOver, Dynamic Type, system appearance, reduced motion, hardware and software keyboards, large text, dismissal and back navigation. Preserve selection when the keyboard opens.

**Acceptance journey.** On a signed physical iPhone install, create a new space, import a source, write and format a note, schedule an alarm, record an answer, work offline, reopen and resolve the returned revision. Repeat with the microphone denied and an expired session.

## iPadOS

An installed iPad application is mandatory. A universal Apple archive can contain both phone and tablet experiences. The iPad has an independent design and must pass a separate physical-device evaluation.

### The study desk

1. Open a project from the sidebar. Keep a PDF in one pane and an editable notebook in another. Pin the current source, resize the panes and collapse the sidebar. The inspector can show a citation, recording, review or tool without losing the active page.
2. Highlight a sentence, write next to a chart with Apple Pencil, and drag an excerpt into a typed explanation. The citation carries its document, version and page. Tap it to return to the original.
3. Switch to a narrow window or portrait view. Keep the selection, ink, active timer, PDF zoom and scroll position. Open a second scene where supported. Each scene keeps its own draft and context.
4. Start a focus block, create a lecture marker, answer a practice question, review a deadline and open a notification on iPad without another device.
5. Save offline, close the app and resume. Export an annotated copy through Files. Keep the original PDF and editable ink. Open the result on the web and follow the citation from an iPhone.

### Input and document behavior

The first iPad note opens on its own full-screen sheet with a compact tool strip. Back returns to the note. The page picker and menu bring up other sheets, typed text or paper settings as needed. Keep the sidebar, account controls and keyboard editor off the writing surface. Write immediately with Apple Pencil, with or without an account or a connection. Switch between the keyboard and handwriting inside the same note. Choose finger drawing explicitly. Keep a resting palm from marking the sheet. Offer blank, ruled, squared and dotted paper, a page navigator with thumbnails, recoverable page removal and tool choices that stay in reach.

Let a student select and rearrange handwriting, text and diagrams, refine a shape, bookmark a sheet and search for a handwritten passage. Review uncertain recognition beside the original. Converting to text or sharing selected pages must keep the editable notebook intact. Ask before sending handwriting for remote recognition.

Use [PencilKit](https://developer.apple.com/documentation/pencilkit) for native Pencil and touch input and [PDFKit](https://developer.apple.com/documentation/pdfkit) for document viewing and annotation. Provide pen, highlight, selection, eraser, undo, redo, page organization, zoom and touch navigation. Distinguish drawing from panning. Missing Pencil hardware cannot block typing, review or navigation.

Bind ink to stable page and source identities in document coordinates. Store editable strokes plus a portable representation for other clients. Rotation, resize, zoom and export must preserve alignment. If a new PDF removes the page, preserve the original and request reattachment. Preserve concurrent drawing versions until the owner resolves them.

Provide discoverable shortcuts, tab navigation, pointer selection, drag and drop, Files import and export, VoiceOver labels and independent [window state](https://developer.apple.com/documentation/swiftui/windows). Verify compact and large tablet layouts. A phone layout stretched across a tablet screen fails acceptance.

## Website and authenticated web application

The website is a complete standalone route into Carry. A person with only a laptop must be able to create, manage, export and return to personal work. A visitor never lands in a shared project. These route names describe the intended navigation.

| Destination | Required content and behavior |
| --- | --- |
| Home, features and platforms | Product explanation, real screenshots as available, device capabilities, sign-up and sign-in, working navigation, current installation options and accurate availability. |
| Help, contact, privacy, terms, accessibility | Findable support, account and data controls, platform limitations, consent and retention explanations. Accessible error and missing-page recovery. |
| Authentication and onboarding | Registration, verification, recovery, sign-out, return from a protected link, first-space creation, import and optional notification setup. |
| Today and calendar | Daily agenda, routines, Pomodoro, time blocks, deadline conflicts, schedule changes, notification center and system capabilities. |
| Project and document pages | Stable locations, sidebar, resizable editor, source and activity panels, keyboard shortcuts, autosave, search, selection, drag-and-drop files, annotations, comments, download and revision review. |
| Capture, agent, library and learning | File and microphone capture, editable transcripts, cited answers, memory controls, lecture review and practice. |
| Tools and review | Create and test live tools against personal data. Review differences, sync conflicts, guest questions and pending approvals. |
| Account and settings | Device management, integration connection and revocation, notification routes, data management, export, recovery and deletion. |

A deep link must survive refresh, browser navigation and sign-in. A second tab must not overwrite the first draft. Provide recoverable local edits, explicit offline preparation, storage checks and supported-browser Web Push. An open tab is insufficient to promise a wake-up alarm. The full web experience must work without installing a phone client.

Check current Chromium, Firefox and Safari on desktop, plus narrow mobile layouts. Include keyboard-only operation, screen readers, zoom, reduced motion, denied permissions, cached-client upgrades, lost connectivity, sleeping services and failed uploads. Verify production HTTPS, route access boundaries, deployment rollback, health monitoring and a restore from backup.

## Android

This platform is deferred. The current native apps are for iPhone and iPad.

## Cross-device guarantees

- Opening another client restores the last accepted work, including task, source, revision, reading position, pending question and next action. Show when it last synchronized. Never imply a remote device has a disconnected edit.
- An edit has a stable identity. Retrying after a lost acknowledgement produces a single visible revision. A durable local queue survives relaunch. Background transfer is opportunistic, and foreground recovery is mandatory.
- An accepted server revision and an independently edited draft can coexist. Show the authoring device and changes and allow keep either, combine or defer. Keep both versions until the owner chooses.
- A task has one current timer owner and an explicit alert route. Other devices display the state. Transfer requires acknowledgement. After reconnecting, an obsolete snooze cannot reopen completed work.
- Revocation blocks further access at the service. Explain the timing limits of clearing already downloaded material on an offline client. Preserve the original account boundary when recovering local changes.

## Delivery standard

An Apple release needs a signed archive and verified installation and update on both physical device classes through an authorized distribution path such as [TestFlight](https://developer.apple.com/testflight/). The website and signed-in web application require their own working production deployment. Record the actual build, OS, browser, capability, observed result and gaps separately.

A screenshot, responsive breakpoint, simulator, embedded browser or recorded walkthrough cannot establish that an installed app works. A preview containing fictional data cannot establish that a person can create and recover their own workspace. Public store publication remains a separate release decision.
