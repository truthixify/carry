# Carry product specification

**Working name** · Carry  
**Stage** · Product vision and development builds, 28 December 2026  
**Current native applications** · iPhone and iPadOS

Carry is a personal workspace that helps you decide what to work on, gives you the right materials for the time and device you have, and brings the result back to the project where it belongs.

A note, a deadline and a recording often describe the same piece of work. Carry keeps those relationships intact. Its personal agent can prepare a session, remember an interruption, suggest a useful action, and explain what changed while you were away.

This document defines the intended experience. The [development guide](development.md) identifies which parts work in the current clients and what has been tested. The [coursework preview](preview.md) is a separate sample.

The [application requirements](platforms.md) and [alarm and notification requirements](notifications.md) are part of this specification. The iPhone and iPad apps must support real accounts, original content and independent use. Verify them separately. The existing browser workspace has its own release requirements.

## Contents

- [Who Carry is for](#who-carry-is-for)
- [A day with Carry](#a-day-with-carry)
- [The workspace](#the-workspace)
- [Planning and focus](#planning-and-focus)
- [Continuing a task anywhere](#continuing-a-task-anywhere)
- [Notes that become tools](#notes-that-become-tools)
- [Learning from experience](#learning-from-experience)
- [Voice and personal memory](#voice-and-personal-memory)
- [Devices and continuity](#devices-and-continuity)
- [The personal computer behind Carry](#the-personal-computer-behind-carry)
- [Trust and control](#trust-and-control)
- [What success looks like](#what-success-looks-like)

## Who Carry is for

Start with a student writing a substantial assignment across classes, a shared computer, a commute and periods of unreliable internet. This person already takes notes. The hard part is turning scattered material and short windows of time into progress on a specific deliverable.

| Person | Recurring problem | Useful result |
| --- | --- | --- |
| Student | A lecture, reading list and draft live in different places. | Reopen the missing explanation beside the exact problem it helps solve. |
| Researcher or writer | A source gets revised after it was cited. | See which claims deserve a second look, with the old and new sources side by side. |
| Developer | A bug is fixed in a hurry and the lesson is forgotten. | Practice the underlying idea later against a fresh test case. |
| Freelancer or founder | A verbal request arrives while the laptop is closed. | Put the request, supporting material and proposed change in the correct client project. |
| Tutor or business owner | Routine records outgrow a freeform note. | Add useful controls to the existing record and keep its history. |
| Creator | One recording session supplies several pieces of work. | See which missing take would finish the most drafts. |

The same person might study, run a small business and create content. Each space gets its own files, calendar commitments, permissions and memory. A personal overview can show available time across spaces without mixing their private contents.

## A day with Carry

Ada is finishing a thesis. Her project contains a brief, a source table, reading notes, a draft and her supervisor’s comments.

| When | Ada’s day | Carry’s part |
| --- | --- | --- |
| 6:30 a.m. | Her chosen alarm goes off. | The morning brief offers one priority, two fixed commitments and a realistic first focus block. |
| 8 a.m. | She has permission to record a methods lecture. She taps **Lost here** during a difficult example. | The tap keeps its place in the recording alongside the slide and her own question. |
| 10 a.m. | She revisits the example between classes. | Carry plays the relevant passage, explains the prerequisite and checks it with a short question. |
| Noon | A queue leaves her seven minutes with only her phone. | Carry surfaces a supervisor comment. She dictates why she excluded incomplete survey responses. Her words become a proposed paragraph linked to the comment. |
| 2 p.m. | Ada returns to her laptop. | The draft opens at the affected section. She checks the transcript, edits the proposed paragraph and accepts it. |
| 4 p.m. | She starts a 25-minute focus block. | Carry holds routine questions, keeps the source table beside her draft and saves the next unfinished step. |
| 5:30 p.m. | Before leaving Wi-Fi she has a small data budget for the bus ride. | The phone checks the brief, chosen reading, source table and draft. She can open them, mark them up and keep writing offline. |
| 8 p.m. | Her revised source table arrives. | One note refers to a changed value. Carry shows the difference, keeps the independent edits and asks what to do with the disputed claim. |
| 10 p.m. | She closes the day. | Carry records what she finished, suggests a new time for the remaining work and leaves a clear first action for tomorrow. |

## The workspace

### Start with something real

A new user can create a space, import one document or simply write a note. Give them a useful first action without requiring a calendar connection, full document library or personality questionnaire. A user importing a brief could see a proposed deadline, the line it came from and one suggested session.

**Today** gathers the next commitment, the most recent unfinished task and a choice of focus duration. **Spaces** holds ongoing projects. **Capture** accepts text, photos, ink, files and audio. **Review** holds changes, unanswered questions and anything the person must decide. These are proposed views of the same material.

Each project keeps:

- A goal, due dates, tagged notes, source files, links, conversations and a task list.
- The last open passage, selected source, unresolved question and next intended action.
- Linked recordings, annotations and revisions that explain how the work evolved.
- Focus history, recurring routines, saved tools and permissions for that space.
- A readable activity history showing what the person did, what Carry proposed and what was accepted.

Archive a finished project to remove it from the daily queue. Retain its history for deliberate retrieval until the owner deletes it.

### Notes, documents and paper

Support rich text, lists, tables, handwriting, sketches, photos, PDFs, links, short recordings and text transcripts. Keep the original alongside extracted text. A due date or task inferred from a source should open that source at the relevant passage. Ambiguous dates stay open for clarification.

A user can find information by remembered meaning. “What did my supervisor say about sample size?” should return the excerpt, date and project with an option to open the original. Conflicting instructions should appear together.

A new iPad note opens on a writing page of its own. Keep Back, the drawing tools and page navigation within reach. The menu can show typed text, paper choices and sharing. Hide the tools to leave just navigation. Back returns to the same note, and Write restores the selected page without the keyboard.

An iPad note can start with a handwritten equation on an empty page. No typed title, sign-in or network connection should stand between the Pencil and the page. Mix handwriting, diagrams and typed explanations, organize sheets, and reopen the original strokes offline. A person can read those sheets on another client, edit nearby text and still move a stroke on iPad. Search and conversion should take the reader back to the exact handwritten region. See [tablet input and document behavior](platforms.md#input-and-document-behavior).

**Paper Twin** makes a paper page another way to edit a plan. A student prints a study sheet, checks off exercises by hand and photographs the page. Carry compares the marks against the original sheet and the current digital list. A clear tick closes the corresponding unchanged task. A renamed exercise goes to review. Newly added laptop tasks survive. Photographing the same page twice leaves one set of completions. Preserve sketches and uncertain handwriting with the photo. Ordinary unstructured notebooks would need separate recognition and confirmation.

## Planning and focus

### A day that can change

Use commitments, deadlines, recurring tasks, available time, preferred working hours and past session lengths to suggest a realistic schedule. Let the owner set priorities, protect breaks, pin appointments, choose quiet hours and decide how much replanning can happen automatically.

If a class runs late, show which flexible tasks can move and which deadline is now at risk. Offer a shorter session or a new time. Keep externally promised dates and fixed appointments intact until the user explicitly changes them. When work cannot fit, say how much time is missing.

### Alarms, reminders and routines

The [notification specification](notifications.md) defines all alert categories, schedules, system permissions, delivery paths and cross-device action rules. A notification center on every client keeps the history and unresolved work available even when a system banner cannot appear.

Support wake-up alarms, recurring reminders, due-date warnings, session-end alerts, snooze, reschedule and completion. Let people choose the device and how much text appears on a lock screen. Completing a reminder on a connected device should clear its other pending copies. Reconcile offline dismissals on reconnect.

A scheduled job on the remote computer prepares information. A device handles its own local alert. If the platform cannot deliver an exact alarm or the person denies notification permission, explain the limitation and keep an in-app reminder. Never show an unverified wake-up alarm as armed.

### Focus sessions and interruptions

Start a Pomodoro, a custom block or an open-ended session from a task. Show the intended outcome and relevant materials. Pause, resume, extend or end early. At the break, show what changed, ask what remains and offer the next useful step. Time spent alone does not complete a task.

An optional **focus receptionist** can answer questions from a shared office-hours link using only explicitly published information. It can group repeated questions and bring one unresolved issue to the owner at a break. For example, five students asking for an extension get one approved answer. A guest never sees private drafts or the owner’s unrelated projects. This mode does not imply access to outside messaging apps.

## Continuing a task anywhere

### Spare Five

“I have seven minutes and I can speak, but I can’t type.” Carry selects a task with enough context to finish safely on this device. It can offer a short explanation to record, two headlines to compare, a citation to verify, a small practice problem or three flashcards. The person can skip, ask for more context or choose another task.

Each decision stays attached to its destination and the version the person saw. A voice answer becomes a proposed change beside the relevant paragraph. An accepted headline can return to its exact field. If the underlying text changed in the meantime, show both versions before applying it. A queue of small tasks should have a clear end.

### Last Bar

“Twenty-five minutes on the bus, ten megabytes left. What can I finish?” The agent selects a task and assembles the brief, required references, working draft and any prepared exercises. Show file names, expected size, missing dependencies and optional extras. Offer a smaller complete task when the first one is too large.

The device reports **Ready offline** only after checking that it can open the required material locally. Users can inspect the list and remove a pack without losing pending changes. If a download fails, identify the missing item and preserve earlier usable material.

| While disconnected | After reconnecting |
| --- | --- |
| Read saved files, write, annotate, record audio locally, run a local timer and answer prepared exercises. | Send pending work once, resume permitted transcription and compare each source with the version previously used. |
| See what is stored here and what needs a connection. | Apply independent changes and route overlapping changes to review. |
| Keep working through app closure if the device retains the local copy. | Show what reached the workspace, what still needs attention and when the last sync completed. |

A changed source and a conflicting edit are different problems. If an updated table changes 40 responses to 38, preserve Ada’s note and flag its evidence. If two devices rewrote the same sentence, offer a comparison and keep both drafts until she resolves it. Retrying sync must never create a second copy of her recording or apply a decision twice.

## Notes that become tools

**Switchbook** lets a person add behavior to a note they already use. Carry can notice a repeating structure or respond to a direct request. It suggests useful controls, shows how the existing entries would be interpreted and previews the result before activation.

A tutor writes, “David paid for ten lessons and has attended five.” The note offers a register with five remaining credits and a **Lesson completed** button. The tutor later says, “From today, paired lessons use half a credit.” Carry previews the rule on a copy. Earlier lessons retain their original values. After one new paired lesson, David has 4.5 credits. The tutor can inspect the change, correct the effective date or undo it.

The original note remains readable. The owner can change the tool through conversation, inspect its assumptions, export its records or return to a plain note. A tool inherits the boundaries of its project. Connecting outside services or giving it permission to send something requires a separate decision.

| Starting material | Tool the user might want | Useful behavior |
| --- | --- | --- |
| Assignment list | Coursework dashboard | Track dependencies, deadlines and unfinished submissions. |
| Exercise log | Training tracker | Compare sessions and plan the next routine. |
| Tutoring notes | Attendance register | Count remaining credits under the rules in effect on each date. |
| Customer voice notes | Order and capacity planner | Preview a doubled order against existing pickups before offering a time. |
| Exam outline | Study planner | Generate practice from missed concepts and adjust review dates. |
| Client meeting notes | Client and invoice tracker | Link approved deliverables to draft invoices for review. |
| Storyboard | Production calendar and shot list | Identify a missing shot shared by two drafts and update their previews from one approved take. |
| Receipts and costs | Expense tracker | Group confirmed expenses and show how a correction changes totals. |
| Outfit photos and trip schedule | Packing checklist | When a jacket is unavailable, suggest the smallest swap that still covers each event. |

These are examples of the same capability. Start with predictable controls such as counters, lists, schedules, filters and calculations. More advanced tools need their own validation before people rely on them.

## Learning from experience

**Lost Here** captures a moment of confusion without forcing the student to type while a lecturer keeps talking. With permission, use the recording time, slide and student’s own note. Without a recording, keep a manual marker and the material the student supplied. Later, replay the short passage, identify a likely prerequisite and offer a worked example. The learner can move the marker if the confusion began earlier.

**Second Try** uses real mistakes as practice material. A student who skipped the last item in a loop can try a different boundary case on their phone. Run the exercise against known checks and show why it succeeded or failed. Keep the original project untouched. Give a returning learner a fresh example before treating a concept as understood.

Across subjects, build flashcards, explanations, revision queues and practice questions from approved materials. Adapt review frequency to actual answers, upcoming exams and available time. Let students inspect the source and correct mistakes in generated material. The same pattern can help a professional revisit workshop notes or practice a client presentation.

## Voice and personal memory

Voice should be available from the current note, Today or a project. Show when recording starts and ends. Offer typing throughout. Short push-to-talk clips are the initial proposal. Conversational, hands-free use is a longer-term interaction goal.

| Spoken request | Expected response |
| --- | --- |
| “What should I do before my meeting?” | Use the available time and current project to offer one realistic task. |
| “Remind me about the thought I had last Wednesday.” | Return possible matches with dates and original material. Ask which one if unclear. |
| “Move unfinished work to tomorrow.” | Preview what fits, preserve fixed appointments and flag anything that will miss a deadline. |
| “Let’s continue my research proposal.” | Open the right section, supporting material and last unresolved question. |
| “Track the applications I’ve submitted.” | Propose a table from existing notes and ask the user to confirm which records belong. |

Carry should distinguish saved facts, inferred patterns and temporary session context. A person can inspect what is remembered, correct a preference, exclude a project, limit retention or ask Carry to forget something. An inferred habit should be described as an observation with supporting history. It can be wrong.

## Devices and continuity

| Surface | Main job | Priority |
| --- | --- | --- |
| [iPhone](platforms.md#iphone) | Native iOS app, editor, microphone, camera, sharing, alerts and device-local work. | Required |
| [iPad](platforms.md#ipados) | Native iPadOS app, multi-pane desk, editable Pencil ink, PDF references, Files, keyboard, pointer and window restoration. | Required |
| [Website and web application](platforms.md#website-and-authenticated-web-application) | Public pages, sign-in, real personal workspaces and the full editing, calendar, learning, tools and review experience from a browser. | Required |
| [Android](platforms.md#android) | No application in this codebase. | Deferred |
| macOS, Windows and Linux apps | Optional system shortcuts, selected local files and deeper desktop integration. | Later, with the web workspace available first |
| Apple Watch and Wear OS | Eligible phone notifications initially. Dedicated timers, quick completion, voice capture and glanceable next actions later. | Companion surface |

A handoff includes the current task, document location, selected references, outstanding question, session state and unsynced changes. The receiving device should say when it last heard from the other device. A pending edit on a disconnected phone cannot appear on a laptop until it is transferred.

## The personal computer behind Carry

The proposed architecture gives each user a persistent Linux workspace on a Fly.io Sprite. The agent can prepare material, process approved files, maintain tools, run checks and wake on a schedule. It can sleep between jobs. Its persistent storage keeps project history available across sessions.

| Component | Proposed responsibility |
| --- | --- |
| Fly.io Sprites | Run the personal agent, keep durable working state, handle scheduled jobs and isolate temporary work. |
| Box | Supply selected source documents and store approved versions or exports. |
| Deepgram | Transcribe authorized recordings and optionally speak responses. |
| Pinecone | Retrieve related passages across permitted materials when the collection grows. Original documents remain the evidence. |
| WorkOS | AuthKit handles sign-in, recovery and sessions behind [Carry’s sign-in screen](#signing-in-to-sync). Verify live use separately from any connector claim. |
| Device storage and OS services | Keep offline material, pending actions, local timers, permissions and device notifications. |

A remote computer cannot directly operate a phone’s microphone, camera or local alarms. Each client provides those capabilities within the permissions granted to it. The proposed starting stacks are SwiftUI for the Apple apps and the existing Next.js foundation for web. Model choice, hosting layout, per-user cost and recovery targets still need validation.

## Trust and control

- **Ownership.** People control the spaces, files and accounts Carry can access. Explain when material will go to an outside service. Offer permission withdrawal, export and deletion controls.
- **Visibility.** Every consequential suggestion should show its source, what would change and how to decline. Show a readable history of actions, including failures and retries.
- **Authority.** The agent can prepare, organize and draft within settings. Sending, publishing, sharing private material, overwriting originals and committing someone to a new deadline need explicit authorization.
- **Privacy.** Separate public examples from private work. Keep sensitive previews off shared screens and watches by default. Private drafts never become answers in a public queue.
- **Recovery.** Keep the source when transcription fails. Keep the draft when sync fails. Explain what remains if the device loses its local copy before sync. Make unresolved work visible before sign-out or deletion.
- **Accessibility.** Support text alternatives to voice, transcripts, keyboard and screen-reader use, scalable type, reduced motion and status labels that remain meaningful without color.

### Signing in to sync

On iPhone and iPad, let people write locally without an account. Show one **Sign in** button when they want to sync. It opens [hosted AuthKit](https://workos.com/docs/authkit/hosted-ui) in the system authentication session. Use Carry’s [name and branding](https://workos.com/docs/authkit/branding). The page handles email, sign-up, recovery and Google when enabled. Do not duplicate those choices or collect credentials in Carry. Users sign in to Carry without needing a WorkOS dashboard account. Leave Apple sign-in deferred.

After the trusted service verifies the response and the initiating device completes its one-time handoff, close the sheet automatically and return to the original note. Preserve the draft on success, cancellation and failure. Explain retry in Carry. Confirm the destination account and ask before copying a draft. Use the verified identity to reopen the correct workspace. Never merge workspaces by email.

Restore a valid, securely stored device session on launch without opening the sheet. Respect expiration, revocation, sign-out and fresh verification for sensitive operations. A temporary network failure must preserve local work.

Use [staging Google credentials](https://workos.com/docs/integrations/google-oauth) when enabled. Google may display WorkOS during testing. Verify email independently if Google is unavailable. For production, verify app-owned Google credentials and branding. Test on iPhone and iPad with a real hosted sign-in, cancellation, retry, relaunch without another prompt, sign-out, recovery and reopening a synced note on the other device.

## What success looks like

The strongest signal is a person starting a real task on one device, making useful progress in a different setting and voluntarily returning to the same workspace the next day.

Measure time to resume, useful short tasks completed, missing offline materials, duplicate or lost changes, incorrect suggestions corrected by the owner, and repeat use across projects. Test whether people understand why Carry chose an action and whether they trust it enough to bring a second project.

Release requires independently usable applications. A person should be able to start on the web, mark a source with Apple Pencil on iPad, respond by voice on iPhone, finish offline on iPad and reopen the correct result everywhere. Verify each device’s own alerts, permissions, data recovery and accessibility with its actual build.
