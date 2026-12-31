# Carry

**Keep working when your day changes.**

Carry is a personal workspace for students and people who work with information. Start on paper with Apple Pencil, type an explanation on your computer and open the same note on your phone.

**Project stage** · Development builds for iPhone and iPad share an account service with the web app. Handwriting is editable on Apple devices. The browser can read handwritten pages and edit the surrounding text. A physical iPad recovered editable PencilKit strokes across cold launches. A hosted test account prepared two [work sessions](docs/development.md#preparing-a-session) with all clients closed and a dispatcher running. Distribution, full hardware checks, live Box access and unattended recurring dispatch remain open.

[Build and test Carry](docs/development.md) · [Product specification](docs/spec.md) · [Application requirements](docs/platforms.md) · [Alarms and notifications](docs/notifications.md) · [Compare devices](docs/spec.md#devices-and-continuity)

## Write on iPad

A new note opens on [a page of its own](docs/images/handwriting-ipad.png). In an existing note, tap **Write** or a page thumbnail. Start with Apple Pencil, or tap the hand to enable finger drawing. You can write locally before signing in.

- **Back** returns to the same note for typing. **Write** brings back the selected sheet. Each sheet remembers its zoom and position on that device, even after you close Carry.
- **Pages** opens the thumbnails. Use the page menu to name, move, duplicate, share or remove a sheet. Removed sheets can be restored. Once the removal syncs, readers of the current version lose access to that sheet and any photos used only there.
- Pinch to zoom or choose **Zoom in**, **Zoom out**, **Fit page** or **Fit width** under **•••**. That menu also lets you change paper, check existing typed text, hide the tools or share a PDF. The original strokes stay editable.
- Save favorite pens from the color picker. Use **Drawing tools** for the ruler and shape cleanup, **Bookmarks** for a zoomed view, **Arrange selection** to move ink, labels and photos together, and **Find handwriting** for an optional on-device reading. **Export pages** previews the PDF or image before sharing.
- Choose **Study beside note** from the typed editor to read and annotate a PDF. Markup and the PDF reading position stay on the device. A citation you insert becomes part of the note.
- If **Retry local save** appears, keep Carry open. The latest edits are still in memory. Free storage and retry before closing the note.
- **Save to workspace** sends a signed-in draft. If the connection drops, Carry retries the version you asked to save. Later edits stay on the device until you save again. If you sign out with a save pending, sign back in to the same account and choose **Resume save** or confirm that you want to discard the local draft.

Plan the week from **Today → Calendar** on iPhone or **Calendar** in the iPad sidebar. Switch between Agenda, Day, Week and Month. Keep deadlines separate from planned study time, change a recurring class or [review a calendar file](docs/development.md#calendar-on-iphone-and-ipad) before importing it.

Choose **Plan my day** to see which work fits, what would move and how much time is missing. Start **Focus** from a task to track work and breaks, save the next step or offer control to another signed-in iPhone or iPad. Deadlines and task completion remain separate decisions.

With a saved workspace note, open **Spare Five** on Today. Prepare a question, a title choice, a citation check or practice cards. Pick your time and input mode. You can keep an answer, compare it with a proposed edit and leave the note unchanged until you approve the edit.

Use **Lost Here** to mark a confusing moment in a saved note, even without recording. Add a question and select the material to explain. Open **Practice** in Today’s **Study tools** for short reviews or try an array exercise in **Second Try**. [Lecture markers and practice](docs/development.md#lecture-markers-and-practice) explains how the source, checks and earlier attempts stay together.

Open **Voice answers** from Today’s **Study tools** or a project, or choose **Voice answer** in a saved note’s Places menu. Pick a paragraph and type or record a response. Check any correction and proposed edit before sending them to Review. [Voice answers and privacy](docs/development.md#voice-answers-and-privacy) explains local recording, time limits and optional connected speech.

**Project memory** finds current passages, open discussions and accessible files. Pick the projects to search. You can remember an excerpt, revise a preferred study length or exclude the project. [Memory controls](docs/development.md#project-memory) explain how retention and related search work.

Open **Account & devices → Account & data** on iPhone or iPad for [personal downloads and retention](docs/data-and-recovery.md). Choose the projects, recordings, inbox captures and history to save to Files.

Choose **Switchbook** from a saved note’s options or Today’s Study tools. Turn a list, table or transcript into a [private tool](docs/development.md#switchbook), review each record and activate it when ready. Try “David paid for ten lessons and has attended five.” The register shows five credits. Change the paired lesson rate to half a credit, record one paired lesson and check the 4.5 balance in History.

In [Paper Twin](docs/development.md#paper-twin), prepare a PDF of open tasks for a chosen day. Scan it back in, review the marks and compare anything that changed while you were away. You can also keep a freehand notebook page and choose which lines become tasks.

Open **Ask Carry** in Today, a project or a saved note. Try “What should I do before my meeting?” or “Move unfinished work to tomorrow.” You can [check the source](docs/development.md#ask-carry), correct a request and review a single change before accepting it.

**Office hours** lets you preview and publish a small set of facts with sources. Other signed-in Carry users can ask questions through the link. You review exceptions and recipients before sending a private reply. [Office hours and visitor access](docs/development.md#office-hours-and-visitor-access) covers expiration, pausing and withdrawal.

Open **Notifications** from Today or the iPad sidebar. Choose which device should alert you, set quiet hours, review upcoming reminders and try a test. Native wake alarms need supported hardware, software and separate permission. Check [device delivery](docs/development.md#notifications-on-iphone-and-ipad) before relying on one.

Before leaving Wi-Fi, choose **Last Bar** from Today or the iPad sidebar. Pick a saved note, check the download estimate and prepare a study pack. Open **Sync** to see pending changes, transfer progress, recent receipts and your Wi-Fi preference. [Offline study and recovery](docs/development.md#offline-study-and-recovery) explains how to resume and what stays on each device.

To sync, tap **Back** from the writing page, then **Sign in**. On Carry’s sign-in page, use email to sign in, create an account or recover access. Google appears when enabled. The sheet closes automatically and returns you to Carry. A valid session reopens your workspace the next time you launch the app.

Check which account came back before you choose **Copy draft and continue**. The original stays on this device. Review the copy, then tap **Save to workspace** to make it available elsewhere. **Continue without copying** opens the workspace and leaves your local note where it was. To return to that note, sign out and choose **Open on-device drafts**. If the account shown is unfamiliar, tap **Use another account** before copying anything.

## Try the workspace

Use Node.js 24.13 or later with npm. From the project directory, run

```sh
npm ci
npm run dev
```

1. Open [Carry](http://127.0.0.1:3000) and [create a development account](http://127.0.0.1:3000/signup). Use invented work and a separate test passphrase. Keep the recovery code private.
2. Choose **Write a note**, create a space or open a text file. Choose **Save to workspace** to accept the first revision.
3. Sign in to the same account in another browser profile. Open the note. Edit a sentence in each browser before saving either version. Save both, then open **Review** to decide what to keep.

On the web you can [read a source beside your draft](docs/development.md#working-in-a-browser), mark a PDF and keep a project available after closing the browser. For offline startup, use a production build on a personal device and choose **Offline project** while connected.

In a matching development build, use **Quick capture** to save a thought privately before choosing a project. Use **Search workspace** to find a passage in a file, then link it to a task. **Save my place** records the selected words and what you intend to do next. [Following a saved place](docs/development.md#capture-search-and-saved-places) on a different device leaves other windows alone.

Use **Import & export** to bring in a folder of class notes, preview a clean or annotated PDF, or save an editable ZIP. [The format guide](docs/development.md#import-and-export) explains which files restore original drawings, revision history and references. An import always creates a separate project.

For a shared HTTPS workspace, configure the service and native builds together using [the development guide](docs/development.md). A normal account opens empty. The [fictional coursework preview](docs/preview.md) has its own [local entry](http://127.0.0.1:3000/preview), storage and pairing flow.

### Checking a saved revision

If the account has a worker window, **Work sessions** can [prepare a plan from one brief](docs/development.md#preparing-a-session). Choose when preparation should start and check the suggested date against the original passage in **Review**. A separate operator process must be running to wake the worker. Keeping a plan leaves your calendar unchanged.

On an enabled test account, open a saved note and choose **Account & devices**. **Count saved text** queues the saved editor text for that account’s private Fly.io worker. A tester can close the app or tab, return later and see the word and character counts beside the revision. Editing the saved note cancels an outdated request. Jobs require an [operator dispatch](docs/development.md#optional-text-checks). Ordinary notes sync independently.

## A day we’re designing for

The following story describes the planned experience. Apple and web development builds can keep a voice clip locally. Web can prepare a project for offline use. Full cross-device preparation and focus sessions are still planned. The development build can already [review a changed citation](docs/development.md#check-a-citation) against a local file or a simulated provider.

Ada closes her laptop halfway through a chapter. On her phone, she asks, “What can I do in seven minutes?” Carry finds a question her supervisor left beside the sampling section. Ada records an explanation. Her answer stays attached to the question.

Before she leaves campus Wi-Fi, Carry checks that the assignment, table and readings she needs are available on her phone. She keeps writing on the bus. Back online, she discovers someone corrected one figure in the table. Carry shows which paragraph needs another look and keeps the rest of her work intact.

## What belongs together

| Everyday need | What Carry would do |
| --- | --- |
| Remember | Keep typed notes, ink, photos, voice, documents and the source behind each suggestion together. |
| Plan | Build a manageable day around deadlines, alarms, routines, breaks and the time actually available. |
| Focus | Start a session from the exact task, queue interruptions and leave a useful place to resume. |
| Continue | Prepare offline materials, offer short tasks on the phone and review changes on the web. |
| Learn | Revisit a confusing moment in a lecture and practice a weakness using past attempts. |
| Adapt | Turn a recurring note into a tracker, calculator or checklist while retaining its history. |

## Required applications

- **iPhone** — a signed iOS app with on-device editing, capture, alarms, offline work and synchronization.
- **iPad** — an installed iPadOS experience with Apple Pencil, handwriting, PDFs beside notes, multiple windows, keyboard and pointer support.
- **Web** — the product website and a complete signed-in workspace. A person can start with a blank account, work independently in the browser and return to their own documents.

Every application has separate [release requirements](docs/platforms.md#delivery-standard). Native desktop clients and dedicated watch controls are longer-term goals.

The proposed personal agent runs on a Fly.io Sprite. Devices keep the working material needed offline. The person using Carry decides what it can read, remember, change and share.
