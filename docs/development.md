# Carry development builds

[Start Carry](../README.md#try-the-workspace) · [Product requirements](spec.md) · [Client requirements](platforms.md) · [Coursework preview](preview.md)

## Working today

| Client | What you can try | Evidence and open checks |
| --- | --- | --- |
| iPad | Start on a dedicated sheet. Write with PencilKit, type in the same note, arrange pages, share a PDF and save to the workspace. | Development installation and hosted WorkOS sign-in on an iPad Pro. A separate physical test recovered local edits and opened generated PDFs and a ZIP. Touch, rotation and page navigation were tested in the simulator. A hand-drawn page retained nine editable strokes, their force variations and the matching preview across two launches. Palm rejection and physical keyboard testing remain open. |
| iPhone | Start with a typed draft. Choose **Write** to draw with touch or open a page. | Development installation on an iPhone. Drawing, navigation and recovery tested in the simulator. |
| Web | Start from a blank account, organize notes, import text, read handwriting, inspect history and review competing saves. | Account flows tested in Chromium, Chrome, Firefox and WebKit. A prepared web project reopened in Chromium, WebKit and Firefox with networking disabled. |

A temporary WorkOS staging account signed in on both Apple simulators and Chromium through the same HTTPS service. The iPhone note picked up two handwritten sheets on iPad. The iPad later moved an original stroke with the lasso. Both Apple simulators reopened revision 9, including the restored sheet. Separate checks covered a second account, device revocation and recovery on a reserved test domain. The physical iPad sign-in also succeeded. The complete handoff on physical devices, real email delivery and production settings still need verification.

Use fictional notes. These builds have no distribution release, production recovery guarantee, or live Box verification. Saving a notebook does not start a background agent.

## Working in a browser

The following features require matching client and service builds. Use `npm run build` and `npm start` on loopback or a secure origin to test offline opening. The hosted pilot may run an earlier build.

- Drop a file onto a note or select **Files & sources**. Check the project and choose **Save original**. **Read beside note** keeps the current revision visible while you edit. Use arrow keys on the divider to resize the pane. Enter hides it. A narrow window places the reference below the draft.
- Open **Mark up PDF** for a pen or highlighter. Marks stay in this browser with that file revision. **Download page** produces a flattened PDF of that one page. Select **Include my marks** to include them. The original remains available separately.
- Use **Link to question** or **Link to revision** to return to a saved discussion or version. A link grants no access. A reviewer needs a current invitation they have accepted.
- **Quick capture** offers **Voice** and **Camera**. It asks for each input only when you start it. Allow up to two minutes per recording. Stop to listen or retake. Switching away ends capture. Revisit the same capture mode to check for an interrupted local copy. Sending uploads the original and typed note to the chosen project or private inbox. No speech provider receives these clips.
- On a personal device, choose **Offline project** and select a project, budget and optional files. An offline phrase unlocks the prepared copy for up to 24 hours within this sign-in. Carry checks the local originals before it shows **Ready offline**. Open the workspace again without a connection, unlock the copy and edit. Choose **Save to workspace** to queue the edit. Reconnecting checks the current account and revision. A missing file needs another download. Connected provider files and online actions require service access.
- Existing drafts, captures and PDF marks use separate browser storage. Closing a tab does not erase them. A private browsing session or storage eviction can erase local work. Removing an offline project keeps pending drafts and service originals. Signing out prevents unlocking the project with that session.
- **Account settings** manages the display name, date preferences, enrolled devices, personal data download and account removal. The public **Delete account** link leads to the same private confirmation. An operator still needs to verify provider, worker and backup cleanup. Use invented accounts for tests.

The [desk checks](../e2e/reading-desk.spec.ts), [capture checks](../e2e/browser-capture.spec.ts) and [offline checks](../e2e/offline-browser.spec.ts) use generated files and accounts. The capture checks use synthetic audio and camera frames. Physical recording, assistive technology, Safari and deployed account removal still need verification.

## Writing and navigation

When you reopen Carry, **My Notes** starts on **All notes**. Browse the current workspace’s notes across projects or, while signed out, this device’s local notes. A local edit appears in place of the saved version. Tap a note to open it. The last note keeps its place, including the writing page or document you left open.

**My Notes** is at the top of the iPad sidebar and in the first tab on iPhone. Tap it to clear the search and filters. **Back** keeps the current search. Notes refresh automatically when connected. Pull down on the list to refresh manually.

Use **Search notes** to find titles, typed text or tags on this device. Tap **Date edited** to change the sort order or filter the list. Switch to the gallery to recognize a handwritten page. Notes that contain only handwriting open on paper. To go straight from paper to the list, choose **Paper and options → My Notes**.

[Open the iPad simulator screenshot](images/handwriting-ipad.png). New iPad notes start on paper, even before sign-in. A local draft belongs to that device. Use **Back** for the typed editor, notes and account controls. Use **Write** or a page thumbnail to return. Signing in lets you choose whether to copy the active local note to the account. Choose **Save to workspace** to send that copy.

- Select the pen, pencil, highlighter, eraser or lasso. Tap the color dot for a color and stroke width. Undo and redo operate on the current sheet. On iPad, touch pans until you enable the hand. On iPhone, touch drawing starts enabled.
- Tap **+** or choose **Add page** in the menu on smaller displays. The page count opens thumbnails. Each page has a menu for naming, moving, duplicating, removing and sharing. Restore a sheet from **Removed pages**.
- Use **•••** for **View typed text** when the note has a paragraph, **Hide tools**, paper style, zoom and PDF sharing. Pinch around a point to magnify it. Use **Fit page** to see the entire sheet or **Fit width** to fill the available space. Each sheet remembers its own zoom and center on this device. Returning to a fitted page keeps the whole sheet in view. Zooming and panning leave the shared revision and other devices’ views alone. Back and page navigation stay available. A shared PDF contains rendered pages. Keep the notebook for editable strokes.
- The cloud button sends a signed-in draft. The menu also shows the save state. A pending receipt means the service has yet to confirm delivery. If local storage fails, keep Carry open, free up space and retry the local save.

### Handwriting, reference and capture

- Save a favorite from the ink color picker. Up to six favorites and the selected pen stay on this device. **Drawing tools** includes a ruler, magnification, preferences for compatible Pencil gestures, and line, oval, triangle and rectangle refinement. Undo returns the original stroke. **Bookmarks** records an exact view for this notebook.
- To start notes with blank, ruled, grid or dotted paper, open **Paper and options → Paper → New notes on this device**. The choice stays with the local notebook. The main paper choices change only the current sheet. Another page in that note inherits the current style.
- Choose **Drawing tools → Magnify writing area**. Touch a point on the small page map or move with the arrows. **Return to previous view** restores your earlier zoom. Switching views keeps the drawing and undo history together.
- Open **Notebook pages → Read continuously** to scroll through visible sheets. The reader remembers a page separately from the one you were writing on. Choose **Write** beside a page to edit its original strokes.
- Use **Paper and options → Add text to paper** for a label. Carry wraps the words and sizes the new box. After editing a label or opening an older drawing, use **Back to note → Edit document → Fit box to text** if some words are outside the box. Previewing a copy with text requires every included label to fit. You can also turn off text for that copy. Importing an older editable file preserves the full words even if the preview omits an undersized box.
- In **Arrange selection**, draw a box around ink, labels and placed photos or open **Selection → Choose items**. The list shows each stroke, text label and photo with its position. Pick individual items even where they overlap. Use **Align and layer** to move by small steps without dragging. You can also drag the group, rotate, resize or choose **Copy**, another sheet and **Paste**. Undo or cancel before **Apply**. A newer edit prevents the whole arrangement from being committed. A changed or unavailable photo needs its original revision.
- Choose **Paper and options → Find handwriting**. The default is **This notebook**. In a signed-in project, **This project** can search other downloaded notebooks even when the current page is blank. Newer edits on this device take precedence over saved sheets. Removed, archived and inaccessible material stays out. Guest notebooks are searched one at a time.
- Choose a language available on the device and tap **Read handwriting on this device**. Apple Vision proposes lines for review. Search by word and select a match to compare it with the highlighted ink. **Return to this line** opens the original region. **Insert linked paragraph** adds the corrected text to the source notebook’s local draft. After saving, **Edit document → Section options → Show original writing** follows that paragraph back to the sheet. The link becomes unavailable when its source changes. Recognition can miss handwritten words or equations.
- While writing, open **Paper and options → Import & export → Export pages**. Choose sheets for a PDF or one for a PNG. PDF supports original size, A4, A5 and US Letter. Turn off paper guides or placed objects if needed, then review the copy.
- For an editable copy without signing in, select **Editable → Preview copy → Save to Files**. A `.carryink` file holds the selected drawings and optional paper guides. **Include text boxes** is off by default. Photos, page names, bookmarks, recognition results, removed pages and the separate typed note stay out. The file contains original stroke details and has no encryption of its own.
- In the destination note, choose **Paper and options → Import & export → Import editable pages**. Select a `.carryink` file up to 8 MB. Carry rebuilds the preview from the drawing data. **Add pages to this note** appends independent sheets to the local draft, keeping any earlier upload separate. Use the project’s **Import & export** for an editable project ZIP.
- Open **Keyboard shortcuts** from **Note options** or **Paper and options**, or press Command–/. Use Option–Command–K for Calendar, Option–Command–T for Focus and Shift–Command–T after reviewing the task and duration in Focus. The guide includes the keys for navigation, editing and working beside a source.
- On iPad, **Study beside note** pins a PDF beside the draft. Use **Reference** in compact layouts. Search a page, select an excerpt or area and insert a citation with Shift–Command–K. Move between note and reference with Option–Command–1 and Option–Command–2. A changed PDF offers a page comparison before moving marks.
- On iPad, choose **Note options → Note inspector** or press Option–Command–J. Follow an attached quotation or linked line of handwriting, open a file or review proposed changes. Closing the inspector brings back your pinned PDF. The panel, drawing tool, page thumbnails, search bar and zoom belong to that window. Search words and finger drawing mode stay out of the saved layout. Choosing a different PDF starts in scroll mode.
- For an imported project PDF, choose **Link PDF page** and review the attachment before adding it to your draft. The first link attaches the full original if it is missing from this note. Later links reuse that attachment. Save the note, open **Edit document** on another signed-in device and choose **Open cited page** in the quotation’s section menu. The page opens at the cited region. A newer file version stays separate.
- **Quote only** keeps the jump to the original on this device. This also applies to keyboard insertion and PDFs picked from local Files. The quotation and its attribution can sync. Private highlights, drawings and margin notes stay on the device. A marked export includes those marks. Sharing a note or exporting a file can disclose its quoted text. Check file permissions before sharing the original.
- After a project PDF changes, choose **Review version** on the original. Compare both pages and the marks that will move. A unique matching passage opens in the new PDF with **Back to cited PDF** for the original. A repeated or missing page keeps the old citation. You can choose where to copy marks or leave them behind. The quotation and its saved file revision stay unchanged.
- In **PDF tools**, **Save original PDF** previews the unchanged file. **Save marked PDF** shows the ink, highlights and margin notes from every page. Scroll or zoom to inspect the copy. Choose **Save to Files** to write it, or **Cancel** to return to the reference. A change to the source, access or included marks requires a fresh preview.
- A long typed note remembers where you were reading in each window. Scroll away from the cursor, reopen the same draft or resize the reference pane to return to that line. A change to the paragraph invalidates the saved reading position.
- **Note windows** can open the saved version in a second iPad window with an independent draft. A guest can open a separate local copy. For a signed-in note, **Compare drafts** shows both unsaved paragraphs. Select a phrase in one window and choose **Select the same words here** in the other. Carry leaves both drafts alone if the phrase has moved to more than one place. Close a window, then pick it from **Note windows** to resume editing. Saving competing changes sends them to Review. Signing out locks the other windows. Closing a window with a running or paused focus session keeps its timer. If you try to start a second session, **Open timer window** returns you to the first.
- On iPhone, **Today** resumes the selected note. **Spaces** returns to projects. **Capture** offers Files, photos, a scanner and voice clips. Apple builds keep these originals on the device until you choose their destination. Closing the app stops a recording. **Review** shows pending work. Camera, Pencil gestures and live microphone interruption checks need real hardware.

## Calendar on iPhone and iPad

Open **Calendar** from Today on iPhone or from the iPad sidebar. Use **+** to add a commitment, or select a task without a time. A start, an estimate, a hard deadline and a reminder lead have different meanings. Pin an exam, move a flexible study block or edit one class and keep the rest of its series. The menu provides an alternative to dragging. Review the proposed change before saving it.

For a flexible timed task, routine or study block marked **Time overlap**, open its options and choose **Resolve overlap**. Check the suggested times within your study hours. Use Command–1, Command–2 or Command–3 to select a suggestion, then **Move this date** to accept. **Cancel** leaves the calendar untouched. Each suggestion keeps the duration and deadline and respects the gap between commitments. A private event or a commitment from a different project appears as busy time.

If someone edits the reminders after you move an entry, choose **Review original time** in its options or in your decisions under **Plan my day**. Check the new reminder times. **Restore time** puts back the original start and keeps the other edits. An overlap requires a separate choice. A new deadline or earliest start can prevent the move.

Choose **Plan my day** to set study hours, gaps and project exclusions. Compare proposed times and any shortfall. Save only the changes you choose. A newly synced commitment can invalidate an older proposal. With duration learning enabled on this device, completed focus sessions supply work minutes for estimates. Breaks do not count.

Open the menu on an open task, study block or routine and choose **Start focus**. Choose a 25-minute block, set your own length or start an open session. Elapsed time survives a relaunch. Check the device time if Carry detects a clock change. An elapsed block waits for your next action. **End session** saves progress and the next step. Mark the task complete separately in session history.

Type progress, a question or a next step in **Focus**. Unsubmitted text stays on this device and reopens with the timer. **Save checkpoint** adds an entry without ending the interval. Focus and session history show the latest 40 checkpoints per session, including the elapsed time when each was saved.

If the other device finishes while you’re offline, a late checkpoint stays under **On-device checkpoints**. Compare your words with the finished session. Choose **Use as task’s next step** to review a change to the original task. The timer stays finished. You can remove the local copy separately.

While signed in, offer a timer to another iPhone or iPad from **Transfer**. Open **Focus** on the other device and accept. Control stays with the sender until confirmation. A request expires after two minutes. A disconnected device can still display a stale timer until it syncs. Review a competing local change to keep a copy of it. If the controlling device is revoked, the service pauses the timer until a signed-in device takes over.

Open **Spare Five** from a saved note and choose **Prepare a short task**. Pick a paragraph, or use **Answer in Spare Five** on an open question in your project. The list uses tasks prepared on this device. Tap the countdown to shorten the session. Choose **Quiet · type** to work without recording. **Another task** shows what still fits in the time left.

**Save draft and skip** keeps your answer on this device. When the list ends, expand the skipped question and choose **Resume this answer**. Compare the original passage and your proposed wording before sending to Review. A changed source or unavailable recording can block approval without deleting your words. A title change affects only the title.

Recording requires microphone access. **Transcribe on this device** checks [on-device recognition support](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition) and requires [local recognition](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition). Audio stays local unless you explicitly attach it. Attaching the original adds a recording to the selected project. Declining a rewrite keeps the original answer. Sending an answer to Review does not post a reply.

**Calendar files** previews selected iCalendar files. Give a revised file the same calendar name and space to compare entries. Inspect moved classes, conflicts and cancellations before choosing what to apply. A missing event stays unless you explicitly select removal. Unknown zones and unsupported repeat patterns need review. Import is a one-time copy. No external calendar stays connected. Export a date range and select individual entries or series. Busy-only export hides titles. Goals, source files, attachments, notes, guests and reminders stay out.

If an updated file includes a skipped or cancelled class again, select the series and open **Review skipped and cancelled dates**. Turn on the dates you want back, then confirm the import. Without that choice the dates stay off your schedule. **Restore removed series** brings back a previously removed series with its history when the calendar supplies a newer version.

On-device calendars remain local. A signed-in workspace queues changes for sync. Review a queued change before resuming it under a new device session. An imported calendar is private to its owner. A saved reminder lead alone does not confirm device delivery.

## Voice answers and privacy

Use **Voice answers** with a saved paragraph or **Answer with voice** on an open question. You can type throughout. Recording needs permission and stops after ten minutes. A local draft keeps the original clip, timed words when available, corrections and proposed wording separate. You can listen from a word, retake a clip or delete the local answer. A local answer stays until removed. Sending the answer to Review shares the text and its references. Approving and applying a paragraph edit are separate steps.

To use an existing M4A answer, select **Choose a voice memo** in Files. Preview the audio and choose **Add recording here**. Carry keeps an audio-only copy on this device. Your original stays in Files. A second take stays separate until you select it. The same ten-minute and 8 MB limits apply.

Open **Check project sources** from an answer or **Find project context** from a session. These views stay in that project. You can use your answer as a starting point or type a separate question. **Clear search** leaves your answer intact. Tap **Done** to hide the keyboard, then **Find exact words**. If no passage matches, choose **Include related passages** and review the words that would go to Pinecone before confirming. The first matching passage or a search message comes into view. Open the original before returning to your draft. Searching leaves your recording and note unchanged.

For a saved paragraph, choose **Voice answers for this note** from the note menu. Type or record an answer. From **Check project sources**, inspect a text, Markdown or PDF passage and choose **Cite in answer**. This prepares an addition on the device. **Send to Review** lets a second device open the proposed citation, compare the wording and decide. Approval and application are separate actions. The source must still be available in the same project. Applying adds a citation to the new words and keeps the earlier note revision. Forgetting the lookup later leaves the citation in the note.

For **Hands-free practice**, prepare two unanswered questions in the same project. Choose two or five minutes and confirm permission to record and play aloud. The app reads a question, records a clip until a pause or 30 seconds, requests on-device transcription and reads the result aloud. **Stop now** cuts the session short. A spoken stop is checked when a clip ends. Interruption, a route change or leaving the foreground stops the session. This requires a supported language on a device with local recognition. Physical microphone, interruption and timing checks remain open.

Connected speech requires explicit setup. First send a copy to Carry for 1, 7 or 30 days. A second confirmation authorizes sending the clip to Deepgram. Generating a spoken question or answer needs separate permission. The [Sprite connector](https://fly.io/sprites/ecosystem/) uses [recorded transcription](https://developers.deepgram.com/reference/speech-to-text/listen-pre-recorded) and [buffered playback](https://developers.deepgram.com/reference/text-to-speech/speak-request). Carry checks the destination and sources again at dispatch and review. Check a lost receipt before retrying. An uncertain provider request is never sent automatically a second time. Withdrawal removes the service copy and stops pending work. It cannot reverse prior processing. Review history and local drafts are separate. Expired copies are inaccessible and cleared on subsequent service access.

Operators can run `node scripts/speech-and-memory-connections.ts deepgram` on an authorized Sprite to list opaque selectors. The optional service-only `CARRY_SPEECH_BINDINGS` array takes one entry per WorkOS workspace with `owner`, `connector`, `dailySeconds`, `dailyCharacters`, `listenMicros` per second and `speakMicros` per character. The last two are estimates in millionths of a US dollar. Configure limits and verify current rates before enabling any calls. [Fly](https://fly.io/sprites/ecosystem/) also runs a billable sample transcription when saving or testing a Deepgram key. Tests in `tests/voice.test.ts` use an isolated provider. The simulator scenario `voice` verifies the typed fallback and an approved edit through the local service. A separate staging check transcribed a short imported recording through Deepgram and linked the returned words to an answer. Billing, generated speech and physical microphone behavior require separate checks.

## Project memory

Open **Study tools → Project memory** from the sidebar or Today, or open **Project memory** inside a project. Exact lookup checks current text paragraphs, unresolved discussion messages and accessible file passages in the selected projects. A dated source opens its paragraph, original discussion or file location. Several matches are presented together for comparison. **Remember this passage** keeps a versioned reference for 1, 7, 30 or 90 days. A replaced file, resolved question, inaccessible source or changed note must be checked again. Forgetting the reference keeps the original available to ordinary lookup.

**Controls** separates a chosen study-block length from suggestions based on recent focus lengths. Earlier suggestions must be reviewed again when their basis changes. Excluding a project hides its associations and removes learned lengths on the device after sync. Pausing learning stops new observations and related searches. An explicit preference remains editable. Temporary context belongs to this view and expires when the timer ends or the view closes.

Related search is optional. It requires a WorkOS workspace, an approved [Pinecone connector on a Sprite](https://fly.io/sprites/ecosystem/) and an existing 1,024-dimensional cosine index compatible with [llama-text-embed-v2](https://docs.pinecone.io/models/llama-text-embed-v2). Run `node scripts/speech-and-memory-connections.ts pinecone` on the authorized Sprite for opaque selectors. Each service-only `CARRY_MEMORY_BINDINGS` entry needs `owner`, `connector`, `index`, `dailyRequests` and `dailyCharacters`. Use a JSON array. Requests and UTF-16 character counts are local limits, separate from provider billing.

Inspect the index schema with the current [Pinecone control plane](https://docs.pinecone.io/reference/api/2026-10/control-plane/describe_index) before enabling related search. A dimension and metric alone do not identify the storage model.

- For a legacy vector index, omit `documentProof`. Carry asks before sending selected words for [embedding](https://docs.pinecone.io/reference/api/2025-10/inference/generate-embeddings). It stores vectors and opaque references. A [filtered vector query](https://docs.pinecone.io/reference/api/2025-10/data-plane/query) returns candidates.
- For a [document index](https://docs.pinecone.io/reference/api/2026-10/data-plane/upsert_documents) with integrated embedding on the `chunk_text` field, set `documentProof` to the proof of the single approved passage. This binds the workspace, source version, location and exact words. Pinecone retains a copy of those words. **Review text storage** opens a separate confirmation. Only **Save passage in Pinecone** authorizes that copy. A different passage, an earlier client’s vector consent or a failed vector write cannot authorize text storage.

Both modes require a separate confirmation to send a query. Carry scopes the [search](https://docs.pinecone.io/reference/api/2026-10/data-plane/search_documents) by workspace, project and eligible passage. It checks the current original and access again before showing any excerpt. **Forget fact** immediately excludes the result. **Check index** sends pending [removals](https://docs.pinecone.io/reference/api/2026-10/data-plane/delete_documents) and checks [visibility](https://docs.pinecone.io/reference/api/2026-10/data-plane/fetch_documents) by ID. A removal receipt stays pending until absence is confirmed. Reconnect the same index to finish outstanding removals. Exact lookup remains available without a connector.

Account deletion retains opaque removal receipts. For a retired account an operator can set `CARRY_RETIRED_MEMORY_BINDING` to the former binding object, set the account database path and explicitly authorize up to two requests with `node scripts/retire-memory.ts --confirm-two-requests`. Each pass checks up to 30 pending receipts. An uncertain write retains its removal receipt for at least two minutes from dispatch. No paid service is required for the isolated adapter tests in `tests/memory.test.ts`. The simulator scenario `memory` covers lookup, preferences, exclusion and forgetting. In a staging workspace, the iPad simulator confirmed text storage and verified the indexed passage. The iPhone simulator searched with different wording, opened the original and attached its citation. Exact lookup remained available during a temporary related-search failure. Removal latency, provider charges and live search on legacy vector indexes require separate checks.

## Lecture markers and practice

Open **Lost Here** from Today, a project or a saved note. A marker can include a timestamp, question, selected text, a handwritten region and a slide reference. The marker starts on this device. Recording is optional. Ask attendees before recording. A recording made here stays on the device until you explicitly send the full original to your private project. Preview the time range and check the transcript before sharing it with the project. A marker on another device can still be useful when the audio stays local.

**Save and explain** uses the selected material on the Carry service. Check the quoted source separately from the explanation and worked example. The current rules cover explicit definitions and a few calculations including means, slope, rates and percentages. A question with too little support asks for more context. Compare the prerequisite or return to the original when a quick check is missed. Choose **Practice this mistake** for a fresh question.

Under **Study tools**, choose **Practice** and **Make practice**. Select a saved passage or marker, check the selection and optionally choose an exam from that project. Review suggestions fit within your study hours, daily minutes and open time. Moving a review leaves the exam unchanged. Two different checked examples are needed for mastery. A self-assessment or a repeated corrected prompt can’t establish it. Corrections start a fresh assessment and preserve earlier attempts in history.

**Second Try** uses a fixed array-sum exercise. Change the starting index, loop boundary or update, then compare the observed and expected sums on four arrays. The exercise has no access to project code or connectors. In **Last Bar**, choose a question or lecture marker for a saved note. Keep the app’s offline access current. Carry checks the prepared material and saves answers here until it can confirm them with the service. Refresh the pack after its question, exam or source changes. A rejected answer can be kept separately on the device.

## Language and accessibility on iPhone and iPad

The Apple client targets iOS and iPadOS 17 or later. Choose **Account & devices → Account & data → Language & region**. Before sign-in choose **Language & region** from device settings. A local preference stays with on-device drafts. Saving while signed in synchronizes that account's name and preferences. If two devices change settings at once, the older one must reload and review the latest choices.

| Feature | Choices | What happens to existing work |
| --- | --- | --- |
| Interface | System default, English, French or Arabic | English is the baseline. French and Arabic cover core editing, account, navigation, region and selected study controls. Other labels, errors and explanations can remain in English. Arabic uses right-to-left layout. |
| Dates and times | Time zone, date length, system clock, 12 or 24 hours, week starting Saturday, Sunday or Monday | Display changes leave timed deadlines and recurring events in their original zones. A register day or printed plan keeps its calendar date. |
| Amounts | Numeric fields accept decimal commas in French, Arabic digits and the Arabic decimal separator | Calculations and editable archives keep their original units and canonical numbers. Ambiguous grouping is rejected. Text and citations are never translated or converted. |
| Transcription | System default, English, French, German, Spanish, Italian, Portuguese, Dutch or multilingual | Spoken requests, study clips, lecture windows and tools use the selected language. Multilingual uses the device locale for on-device recognition. Connected speech requires an explicit confirmation and a supported language. Retries keep the original choice. If recognition is unavailable, type instead. Saved recordings stay available. |
| Ask Carry replies | System default, English, French or Arabic | This choice is independent of the interface and transcription. Unsupported device languages and untranslated explanations fall back to English. Earlier accounts default to English. The app offers the new choices for local drafts and accounts whose service supports them. |
| Other generated explanations | English | Original notes, quotations, names and recordings keep their original language. |

In **Language & region**, choose the interface, transcription and reply languages and check the preview before saving. Ask Carry can search for a passage in any script with **Find**, **Chercher**, **Trouver** or **ابحث عن** followed by the exact phrase in quotation marks. The French and Arabic request examples under **Try a request** use a fixed vocabulary. Review each suggestion before acting. The app does not translate source material or infer actions from quoted text.

For a text alternative to handwriting open **Back to note**. The printable study plan includes a task list alongside the PDF. The focus timer offers a spoken duration with VoiceOver and announces an interval ending. Pausing, extending and stopping remain separate controls. Simulator text checks do not establish full VoiceOver, keyboard, physical Pencil or speech-provider coverage.

Use the isolated Apple runner below with `node tests/native/apple-recovery.ts region` for settings conflicts and cold launch. The [language handoff](../tests/native/region-ui.ts) runs on a separate local account with `node tests/native/region-ui.ts`. It changes language on both simulators and checks the original saved text and unsent draft separately.

## Help and service status

On iPhone and iPad, open **Help & service status** from the locked screen, **Account & devices** or device settings. Tap **Check service status**. A response confirms that Carry can answer a read request. The status can report paused work, specific unavailable features, or a sign-in or storage problem. Check **Review pending sync** separately for your own receipts. If the service cannot be reached, keep the app installed and save a local copy before troubleshooting.

Choose **Contact support**. Describe the issue without including names, private material, passwords or sign-in codes. You can include the displayed software version, device-save result, counts, approximate age of the oldest attempt and broad reasons for waiting. This is off by default. Review the complete text before tapping **Send request**. Sending uses a separate private reference. Carry does not attach your account credentials, notes, recordings or file names. Whatever you type into the message is sent.

- Keep the reference private. Anyone who knows it can retrieve the reply. It does not authorize account changes.
- When the app is locked, keep your own copy before sending. Otherwise Carry saves the reference with the current account or local workspace on this device. It does not sync to other devices. **Copy reference** places it on this device’s clipboard for two minutes.
- For a lost connection, use **Check receipt** before retrying. Open **Saved references** or enter a reference to check for a reply. Requests expire after 30 days. Swipe a saved row to remove the local reference. Removing it does not recall the report.

### Private service checks

On the authorized host, `node scripts/service-health.ts inspect` reads the configured account database without modifying it. It reports delayed sessions, worker capacity, overdue cleanup, push retries and unanswered support counts. It never prints note contents, credentials, filenames, provider responses or identities. A missing measurement is unknown. A reachable service cannot guarantee device delivery.

Request counters are optional. Set `CARRY_METRICS_DB` to a new absolute file path in a private directory on the service host. Run `node scripts/service-health.ts init` once with the same service user. Keep this file separate from every workspace and backup. Apply the setting to the service process. Inspection now includes 15-minute and 30-day summaries of request counts, errors, latency and slow responses by fixed group. Only validated requests enter these aggregates. Client refusals and status probes are excluded from the success ratio. Connection failures before any request arrives require an independent availability check. The service prunes minute buckets older than 31 days while receiving traffic. Retire the private file when disabling measurement.

To check backup age, set `CARRY_SNAPSHOT_COPY` and `CARRY_RESTORE_RECORD` privately to the last sealed copy and completed restoration record before inspecting. These timestamps show file age only. Verify integrity, access boundaries and receipts through [operator recovery](data-and-recovery.md#operator-recovery). The command does not schedule monitoring or recovery.

For an authorized support operator, `node scripts/support.ts list` lists internal case IDs. Use `node scripts/support.ts read "$ID" "$NEW_PRIVATE_FILE"` in a protected directory and keep the report out of logs and bug trackers. After reviewing and authorizing a reply, `node scripts/support.ts reply "$ID" "$REPLY_FILE"` makes one plain-text answer available to the reference holder. Never request passwords, private note content or authentication codes. Account actions require the account process.

## Usage and limits on iPhone and iPad

Open **Account & devices → Account & data → Usage & limits** after signing in. Pull to refresh or tap **Refresh usage**. Check the time shown before acting on totals. A previous reading can stay visible while the service is unreachable. Another device can use the same allowance. A warning appears at 80%. A full meter blocks additional work of that kind. You can still write on the device, retry after the reset, or export accepted material when the service is reachable.

| Account allowance | How it is counted | What helps |
| --- | --- | --- |
| Original files, 256 MiB | Stored bytes across projects and versions | Try a smaller file. Keep an export before removing anything. |
| Inbox, 128 MiB and 500 clips | Text and originals waiting to be filed | File a clip in the right project or discard an unwanted clip. |
| Voice, 128 MiB and 200 answers | Stored recordings and answer records | Type a response or review and remove unneeded recordings. Deleting audio alone does not erase the answer record. |
| Waiting uploads, 32 MiB and 20 transfers | The full declared size is reserved until completion, cancellation or expiry | Resume the original transfer or cancel it before starting another. |
| Speech and related search | Per-account seconds, characters and request limits from the approved provider bindings. Daily reset at midnight UTC. | Exact lookup and typed answers remain available. Check the original receipt before trying again. |
| Study worker | Capacity, reservations and the last usage report, when available | Review or cancel queued sessions. A reservation can remain until its budget period ends. |

When an upload stops partway through, open **Temporary uploads** on the device that started it. Compare the bytes received with the space reserved and check the expiry. **Release reserved space** pauses that local capture before it removes the waiting service copy. To send the original later, choose **Review local captures**, open the file and tap **Retry capture**. If the upload changed while you were reviewing it, refresh usage before trying again. Other devices show the count and next expiry. Older services show totals only.

The project breakdown, simulated and remote attempts, and traffic recorded on this device have different scopes. Worker estimates can cover earlier attempts. A delayed report does not start another job. Speech estimates use configured rates. These amounts exclude unreported provider costs, backups, network fees and support.

### Operator controls

Set controls in the service and dispatcher environments, then reload the affected processes. Keep them out of app builds. These controls can restrict existing grants. Only the approved service operator can change the deployment.

- Set `CARRY_REMOTE_WORK=paused` to stop new connected work, or set `CARRY_REMOTE_UNTIL` to a UTC time such as `2027-01-01T00:00:00Z`. Omit a control to remove that restriction. A malformed setting pauses connected work.
- Set `CARRY_PAUSED_FEATURES` to a comma-separated subset of `worker`, `speech`, `memory`, `apple` (push delivery) and `box` to isolate a fault. Check active reservations and requests that already left the service before resuming. Privacy cleanup has its own controls.
- Set `CARRY_CONNECTED_REQUESTS_PER_DAY` to a whole number from 0 through 1,000,000 for a shared per-account ceiling on speech sends and related search requests. A two-step search reserves both calls together. Individual provider limits still apply. A lost response can still represent billable work.
- Run `node scripts/capacity-forecast.ts` offline for weekly examples. The worksheet neither requests resources nor changes an operating limit. There are no in-app purchases or automatic renewals in these builds.

## Account and recovery

[Personal downloads and recovery](data-and-recovery.md) describes ZIP contents, device access, retention and the optional operator journal. The personal copy uses a recent identity check and delivery bound to the preparing session. The selected archive can be read independently. A restored database stays isolated until a separate admission step.

Run `node --test tests/personal-archive.test.ts tests/recovery-store.test.ts tests/box-bindings.test.ts` for the isolated inventory, restore and simulated grant checks. The Apple recovery runner's `personal` scenario verifies a saved phone copy and a tablet copy after additional verification.

For [account removal](data-and-recovery.md#delete-your-account) the local checks are `node --test tests/account-controls.test.ts tests/removal.test.ts tests/recovery-store.test.ts` and `node tests/native/apple-recovery.ts removal`. Both devices independently initiate a request using separate generated accounts. The test holds back a successful response, restarts the service and checks the original receipt. For the settings path, run `CARRY_REMOVAL_DEVICE=iPhone node tests/native/removal-ui.ts` and repeat with `iPad` on the isolated simulator pair. These paths cannot verify deletion in a live provider directory.

## Switchbook

Choose **Switchbook** in the options of a saved note or in Today’s **Study tools**. Use text, list items, tables, or reviewed transcripts saved in a note. Choose an interpretation, inspect the original wording and correct any missing values or uncertain matches. **Keep a draft** saves only on this device. **Save preview** queues a private proposal for the project. Another signed-in device can open it through Notifications or Switchbook. **Activate tool** is a separate decision. Only the owner’s devices can use those controls. Saving or activating a proposal leaves the original note intact.

The [examples](../contracts/v1/tools.json) cover coursework, training, tutoring, orders, exam revision, invoices, production, expenses, packing, applications and a general list. For tables, use field labels as column headers. You can also separate columns with a vertical bar. For example, use *Exercise | Planned sets | Planned reps | Sets | Reps per set* followed by *Press | 3 | 10 | 3 | 8*. The log compares 24 repetitions with the original 30.

**Change controls or rules** accepts typed requests, short on-device speech when supported, and direct edits. Try “Rename Exercise to Movement”, “Show only Movement is Press” or “Add a text field called Gym”. For a lesson register, try “From today, paired lessons use half a credit.” Choose the effective day and review the before and after totals. Existing rows keep their rule unless you explicitly include them. Confirm each backdated recalculation separately. Undo writes a compensating entry and keeps later unrelated work.

The [shared calculation engine](../lib/carry/tool-runtime.cjs) uses [fixed-point arithmetic](../lib/carry/tool-math.cjs). It accepts twelve whole digits and four fractional digits, rounding halves away from zero at each multiplication and division. Quantities with units can be added to quantities with the same unit. Monetary totals keep each currency separate. A blank is unknown, including when zero would be valid. Dates use the Gregorian calendar in the tool’s named time zone. A rule takes effect at local midnight. A single checked copy supports 160 records, 24 fields, 32 rule versions, 12 each of actions, views and totals, 192,000 UTF-16 units of JSON, and 75,000 calculation steps. Each formula is limited to 320 characters, 80 terms and twelve nested levels. The formula editor lists permitted operations. Cycles, incompatible units, unavailable fields, invalid dates, oversized calculations and zero divisors stop the preview. A newer unsupported tool can be saved intact.

While offline, review one change at a time per tool. Sync keeps that copy separate from the last accepted records. If a rule changed elsewhere, compare a waiting addition with the new rate before approval. Changed notes require a fresh mapping decision. **Pause** suspends controls. **Return to plain note** hides the controls and retains the history for reopening. **Export editable copy** writes a private JSON file. **Open an exported tool** checks the calculations, preserves the original file and prepares a new preview with fresh record IDs. Imported history can be read in the file. It grants no approvals or access to other projects.

Check an alternative pickup time, redistribute missed practice in available study time, or prepare an invoice from approved units for one client and currency. These actions only update a reviewed copy or make a separate draft note. No connector, submission, pickup promise, payment, external send or calendar change is authorized by a formula. Review a readable draft before saving or sharing it.

Run `node --test tests/tool-runtime.test.ts tests/tools.test.ts` for calculations, approval, source changes, scope and recovery. [ToolRuntimeTests](../apple/CarryTests/ToolRuntimeTests.swift) and [SwitchbookTests](../apple/CarryTests/SwitchbookTests.swift) exercise the same controls on Apple. The `switchbook` and `families` scenarios in the [isolated recovery runner](../tests/native/apple-recovery.ts) exercise rule conflicts, lost replies, nine independent note sources, edited values, reimport and undo.

## Paper Twin

In Today or a project, open **Paper Twin**. Choose a date and the open tasks to include. After the service registers the edition, open **Preview and print** for a PDF or an accessible task list. The four corner codes contain a random page identifier and corner numbers. The visible text and any saved photos are private material. Each page has room for up to eight tasks and handwritten notes.

Choose the camera, a photo or a scan file. Keep all four corners in view. Rotate, crop or retake the image as needed. A readable sheet shows checkbox crops beside the printed rows. If the page cannot be identified, select a sheet and confirm the matching rows manually. The app keeps the full original, including embedded metadata. When saving a notebook page, correct each chosen suggestion before adding a task. Text recognition runs on the device when available.

The [comparison](../lib/carry/paper-store.ts) checks task identity, project, revision and schedule when a photo reaches the service. Only approved, unchanged matches can complete tasks. A blank box cannot reopen one. Use **Compare again** for a new change or **Undo this completion** while it is still current. A replacement task gets a new history. When offline, the photo and comparison wait separately in Sync.

Run `node --test tests/paper-twin.test.ts` for reprints, rescans, task changes and recovery. [PaperTwinTests](../apple/CarryTests/PaperTwinTests.swift) renders a multipage PDF, distorts a marked page and reads the corner codes and boxes. The `paper` scenario of the [Apple recovery runner](../tests/native/apple-recovery.ts) interrupts the photo workflow between two simulators. Physical prints, photo capture and handwriting recognition need separate checks.

## Ask Carry

Open **Note options → Ask Carry** in a saved note to start with that revision. Close the sheet and open it again from that note to resume an unfinished question while the conversation is still current. A changed revision, changed access or different selection starts a fresh conversation. Local drafts and unfiled captures stay outside the answer. Select a project, all included projects, a saved note or a passage. Excluded projects stay out. A turn keeps its source selection, revision and calendar zone. Use **Try a request** for examples in English, French or Arabic, or type **Find** followed by exact words. Dated results show the saved version or place. When several originals match, open the one you meant. A place with a linked source needs a fresh check before following it.

**Speak a request** records for up to a minute. Transcription requires supported on-device recognition. Check the text and tap **Ask** yourself. Switching to typing drops the unfinished recording. **Input settings** can disable speech for requests on this device. Conversation history holds up to twelve turns in memory and expires after fifteen minutes without another request. Clearing, changing scope or signing out ends it sooner.

Calendar suggestions use occupied time even for private events. A short activity fits before the next commitment with the chosen break. Tomorrow’s plan previews open items, deadlines and work that cannot fit. Confirm one move at a time while online. Open the project’s Activity to check the accepted move or undo a current one. Application suggestions preserve the original lines and leave uncertain entries for review. No request can submit an application, contact someone or publish your notes.

The [assistant checks](assistant-checks.md) cover source accuracy, clarification, authority and latency. To suspend automatic answers without closing the workspace, set the service variable `CARRY_PAUSE_ASSISTANCE` to `lessons`, `office` or `all`. The first pauses source lessons and new exercises that need them. The second sends visitor questions to the owner for review. Exact search and typed questions remain available. Remove the setting only after verifying the affected cases.

## Office hours and visitor access

Open **Office hours** under Today’s **Study tools** or inside a project. Enter exactly the material visitors may read. Each fact needs a question, a statement and a visible source. Preview the page, choose an expiry within 90 days and publish deliberately. The shared link opens in the same Carry app environment. Visitors need a separate signed-in account. They can also paste the link under **Visiting**.

Carry matches a published question or an alternate wording to a single answer and cites the source you entered. Requests for exceptions, personal questions, ambiguous matches and unknown questions go to the owner. Choose **Review every question** to handle all replies personally. Editing your original private note has no effect on a publication. A replacement publishes a new link and removes earlier questions and replies.

Owners see the original questions under visitor labels. Repeated wording can form a group. During an active work interval the service holds new review alerts until the break. Review the proposed reply, citation and exact recipients. **Approve this reply** and **Send approved replies** are separate decisions. Replies go only to the selected visitors’ Carry inboxes. Editing the proposal or changing recipients requires another approval. A retry targets only undelivered replies. Reports stay inside this publication.

The visitor view requires a current connection. Unsent visitor wording can stay on the device. Uploaded questions expire at the earlier of the owner’s and visitor’s retention choices or when the publication ends. Either person can remove a question. Muting holds that visitor’s alerts. Blocking prevents access. Pausing invalidates the link. Publishing again creates a new link. Withdrawal removes the page and its visitor conversations.

## Notifications on iPhone and iPad

Open **Notifications** from Today or the iPad sidebar. Under **Delivery preferences**, choose projects, categories, daily groups, preferred devices and quiet hours. **On this iPhone** or **On this iPad** shows the local permissions and next confirmed request. The two test controls schedule a real request after 20 seconds. An alarm test can ring. Clear it to cancel. A successful request alone cannot prove an audible wake-up.

Choose **Review settings** before saving. For each category, Carry shows the effective setting and what this device can do. Select a project to see its overrides. If a relevant event is available, check its reminder lead, expected timing or reason for waiting. **Back** returns to editing. Only **Save preferences** applies the changes. Confirmation of a device request appears separately in **Device history**.

Imported classes start without alerts. Edit a class in **Calendar** and choose **Reminders** to add one. The app shows a private reminder in the inbox and keeps the class title off the lock screen. Opening the reminder takes you to the saved date.

With local reminders enabled, open **On this iPhone** or **On this iPad** to adjust sound and quiet delivery where the system allows it. **Deliver quietly on this device** sends reminders to Notification Center. Native alarms are separate. **Check other devices** shows when a linked device last reported requests that no longer match your current plan. Check that device before relying on cancellation.

[Local reminders](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app) work from the last confirmed schedule. [AlarmKit](https://developer.apple.com/documentation/alarmkit/scheduling-an-alarm-with-alarmkit) uses its own permission on supported systems. With alarms unavailable, choose a reminder or use Clock. Check the first gap in device settings and reopen Carry to refresh the schedule. An offline device may still act on an older time. Marking an alert read, archiving it or stopping a cue leaves its task or decision open.

Use **New schedule** for a morning or evening brief, wake alarm, departure or reminder. Expand a recurring schedule or open an upcoming occurrence. Choose **Edit this date** for a single change or **Edit from this date** to change the rest of the series. Review the next times before saving. Skipped dates stay skipped. A device that is offline may still ring at the old time until it receives the change.

A brief shows the age of its data. An exam warning inside quiet hours can be moved earlier without moving the exam. The inbox and saved plans remain available when permissions are off.

### Remote notifications

The standard project leaves remote notifications off. A provisioned team can generate `apple/with-push.yml` with XcodeGen and use the matching [Push Notifications capability](https://developer.apple.com/documentation/usernotifications/registering-your-app-with-apns). The debug topic is `app.carrynotes.workspace.dev` in development. The release topic is `app.carrynotes.workspace` in production. Use matching profile entitlements. Check actual delivery independently in each environment.

Both the account service and the authorized dispatch process need the same private `CARRY_ACCOUNTS_DB`, `CARRY_APNS_ENVIRONMENT` (`development` or `production`) and independent 32-byte hexadecimal `CARRY_APNS_STORAGE_KEY`. Keep the [provider signing key](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns) outside the app and source tree. Only the dispatcher needs `CARRY_APNS_TEAM`, `CARRY_APNS_KEY_ID` and `CARRY_APNS_KEY_FILE` pointing at that protected file. The separate process `node scripts/deliver-apple.ts --serve` contacts Apple. Run it only in an authorized environment. No worker starts from a build or test.

Opt in separately on each signed-in device. Choose an immediate or daily category under **Delivery preferences**. The dispatcher sends a generic message with an opaque reference. Carry checks access and loads the destination from the account. Provider submission, device observation and a user action are separate records. The service retains the inbox if a push fails. Local transport tests use an isolated database and an injected response, with no live APNs requests.

## Offline study and recovery

Open **Last Bar → Prepare a study pack** from Today or expand **Files & sharing** in the iPad sidebar and choose **Last Bar**. Pick a saved note and a goal. Review the source revisions, required items, extras, study time and download allowance. The starting allowance is 10 MB. It covers estimated transfer overhead as well as original file sizes. You can require unmetered Wi-Fi, remove extras or add another megabyte before resuming. An interrupted download resumes at a verified boundary. The device checks the saved bytes and opens supported files before reporting them ready. The other device needs its own copy.

Open the pack to read, mark up an available PDF, run an exercise, start Focus or keep a recording locally. Previously prepared material still needs a current offline access window. The service grants up to 24 hours at a time, bounded by device session expiry. Reconnect and check again if that window ends or the source changes. Removing a pack does not delete the workspace note or unsent recordings.

Use **Sync** to see the last check separately from the last accepted change. The queue distinguishes a waiting upload, a draft you have yet to send and a receipt that still needs review. A paused recording can hold its answer while another project saves. If a project has closed, open the local capture to save its original or restore the project before retrying. Review a removed note and choose **Recover as a copy** to start a separate private draft. A competing edit and a changed citation have separate decisions. The citation comparison links back to both authorized file versions when available.

**Sync over Wi-Fi only** pauses automatic updates and queued transfers on metered connections. Sign-in and other online actions you initiate can still use data. A foreground workspace check waits for a change signal and reads the actual content from the service. Leaving the app stops that wait. A refresh larger than 2 MB requires a separate choice. The approval covers the displayed response size, excluding transport overhead. A larger subsequent response needs another choice. The first sign-in, manual file reads and history pages have separate transfer costs.

### Measuring workspace sync

Run `node tests/native/apple-sync-budget.ts` with ports 42772 and 42773 free. The check uses invented accounts, isolated SQLite storage, a Box sample and the actual service route. The following run used the build 28 protocol on local HTTP/1.1, one connection per request. Counts include HTTP headers and framing. They exclude TLS, radio and carrier overhead. Disk values include the database, write-ahead log and shared memory at each checkpoint. SQLite checkpoint timing can change the on-disk figures. No personal material enters the report.

| Workload | Requests | JSON sent / received, bytes | HTTP sent / received, bytes | Store, bytes |
| --- | ---: | ---: | ---: | ---: |
| Initial workspace | 1 | 17 / 6,044 | 243 / 6,217 | 2,129,856 |
| First 30 distinct 2,000-character edits | 30 | 68,751 / 106,765 | 82,965 / 111,925 | 3,761,376 |
| Edit 31 with incremental sync | 1 | 2,292 / 3,560 | 2,766 / 3,732 | 3,814,936 |
| Same receipt with the full response | 1 | 2,292 / 11,926 | 2,520 / 12,099 | 3,814,936 |
| Unchanged reads | 120 | 8,160 / 2,160 | 64,800 / 22,680 | 3,814,936 |
| Catch-up after all 31 edits | 1 | 67 / 9,387 | 538 / 9,560 | 3,814,936 |
| Latest 25 revisions | 1 | 66 / 67,211 | 292 / 67,385 | 3,814,936 |
| Seven older revisions | 1 | 77 / 18,822 | 303 / 18,995 | 3,814,936 |
| Open an earlier citation | 1 | 200 / 1,328 | 427 / 1,500 | 3,814,936 |
| First 196,608 original bytes | 2 | 262,976 / 539 | 263,433 / 883 | 4,037,416 |
| Resume check after service restart | 1 | 497 / 272 | 724 / 444 | 4,041,536 |
| Remaining 235,392 original bytes | 2 | 314,536 / 544 | 314,995 / 888 | 5,652,488 |
| Commit | 1 | 498 / 13,413 | 725 / 13,586 | 5,652,488 |
| Recheck the original receipt | 1 | 497 / 13,413 | 724 / 13,586 | 5,652,488 |
| Large workspace approval prompt | 1 | 67 / 237 | 500 / 408 | 21,864,704 |
| Large workspace, approved download | 1 | 67 / 3,875,362 | 500 / 3,875,537 | 21,864,704 |
| Large workspace, full read | 1 | 17 / 3,875,328 | 243 / 3,875,503 | 21,864,704 |
| Single edit in that workspace | 1 | 325 / 1,588 | 759 / 1,760 | 21,864,704 |
| Download offer after cursor reset | 1 | 67 / 236 | 500 / 407 | 21,864,704 |
| Fresh snapshot after cursor reset | 1 | 67 / 3,873,541 | 500 / 3,873,716 | 21,864,704 |

The first citation still opened from the older page after it left the recent 30 activity entries. The upload produced one linked note and one file. Its status check returned the original receipt. The larger fixture used 10 projects, 1,000 notes, 10,000 dated tasks, 100 files and 100 initial revisions of one note. These are local service measurements. Mobile-network and physical-device results remain open.

## Projects and structured notes

Use the current development clients and matching service together for these features. The earlier hosted builds cover the first shared notebook. New document commands need the updated account service.

- Open **Projects** to find a space, add a folder, set a goal or due date, pin a note and see the project's tasks and Activity. Search uses the selected project's content. Similar names are distinguished by a short part of the stable ID.
- To connect a task to a handwritten problem, save the sheet to a workspace with handwriting links enabled. Open **Paper and options → Add task from page**, type the task, and drag around the original line or choose the top, middle or bottom third. Review the highlighted area, then choose **Save task**. You can also choose a related note and handwritten page when editing a project task.
- In **Projects → Tasks**, choose **Open linked handwriting**. Carry opens the same sheet with the selected area highlighted. Dismissing the highlight leaves the ink unchanged. If that sheet changed or was removed, review the note in the task editor before linking a different region.
- On Apple, **Back** returns from the sheet to the note. Use **Edit document** beside **Write** or open the section count. On web use **Document tools**. A quick paragraph, document sections and handwritten pages belong to the same note.
- Select a passage to add a question, comment or citation. Reordering a section keeps the link. When the referenced words change, the original excerpt stays visible. Select the replacement passage to reattach it. A local excerpt without a saved source is marked separately.
- **Add text to paper** creates a label with page coordinates. The original PencilKit drawing stays editable. The Apple PDF includes the labels. A legacy file reference by itself is not a stored file.
- Opening **History** or **Revision history** lets you compare saved content. Restoring an earlier revision creates a new revision. Undo of an accepted change checks for later overlapping edits first. A conflict can be left for review, combined when safe or kept as an independent note.
- When your own two edits conflict in a single paragraph, choose **Review → Combine edits**. On a service that supports private history, **Keep both wordings in History** saves your original proposal separately. To read it later on either device, reconnect and open **Note options → History → Original wordings** beside the combined revision. This also shows the wording that had already been saved. Turning the option off keeps only the accepted revisions after the decision.
- On iPhone or iPad, open **History → Compare with current → Changed paragraphs**. Choose a section to read the earlier wording, the saved text and any local edits. Pick a version or combine the wording in **Text to keep**. **Apply to draft** updates that one paragraph on this device. Undo or redo the change in the document editor. Other drafts, tables and paper stay in place. Save the note when ready to sync.
- A paragraph must still exist with the same identity in both revisions and the local draft. If the note changes during review, reopen History. The draft keeps current formatting that still fits, and questions on changed words can need reattachment. An already queued save keeps its original content. The newer edit remains available separately.

Review a project's contents before copying, moving, archiving, exporting or removing it. A copy gets new IDs and omits restricted notes and removed sheets. If a private note uses a newer revision of the same file, the copy keeps the revision linked in the included note. Moving a note preserves its removed pages for recovery. The owner’s project JSON is a saved snapshot that includes private notes, recoverable sheets and file metadata. It excludes unsaved drafts, account access and prior note revisions. Archive pauses daily actions. Trash retains content for at least 30 days unless the owner explicitly confirms permanent removal. If removal is interrupted, return to **Archive & Trash** to finish. Drafts left on another device can be recovered into a separate private project without recreating the removed project.

When you edit offline, Carry remembers which sheets were visible in the draft. If the original project disappears, **Recover as a copy** keeps the typed labels from those sheets as text when their drawings are unavailable. Older drafts can lack this page information. In that case Carry leaves out page objects it cannot place. Check the recovered note before discarding the original draft.

## Import and export

Open **Import & export** in the signed-in workspace or choose **PDF or editable ZIP** from a project or note. This flow needs the matching service. The separate page-share action on Apple can still produce a local PDF of a sheet.

| Format | What you can do | What to keep |
| --- | --- | --- |
| Markdown, UTF-8 text and CSV | Import one file, several files, a folder or a ZIP of loose files. Review headings, lists, tables, relative links and supported comments. | The original stays attached. Carry shows nested folders as paths and keeps repeated filenames distinct. An unsupported file is preserved as a binary original. |
| Submission PDF | Choose a project, a note or a retained revision. Preview text, tables, figures, pages, citations and references. Enable comments and questions for an annotated copy. | The PDF is for reading and submission. Importing it stores a source document. Only the editable ZIP can recover the original strokes and note structure. |
| Editable ZIP | Open Markdown and CSV independently. The manifest records layout, internal links, attachments and the versions selected. Original files and handwriting data travel with the package. | Retain an unchanged ZIP for restoration. Import edited Markdown and CSV as a new folder if you change them elsewhere. The report in the ZIP records omissions. |
| Project JSON | Download the saved snapshot from project actions, including private notes, drawings and the source inventory. | This is an inspection format. Download originals separately or use the editable ZIP for a restorable copy. |

A current PDF or editable ZIP omits removed sheets, their text labels and photos attached only there. The original stays available to the owner in **Files & sources**. A photo used elsewhere in the selection stays in the export. Including history can bring back material from earlier revisions. Check the review screen before sharing a download.

Choose up to 200 files, 8 MB per original and 32 MB per transfer. The ordinary file pickers skip hidden files in selected folders. Inspect the selection before uploading, especially the contents of ZIP files. Relative Markdown links resolve within the selection. A comment or question in an HTML comment immediately following a paragraph can attach to it, for example `<!-- comment: Check the units -->`. Broken destinations and unsupported structures appear in the report. Existing work is preserved even if names match. Choose duplicate names or a numbered name for the new project.

Exports use saved work. Private notes, comments, recordings, transcripts and earlier versions are optional and off by default. The submission PDF never includes recordings or transcripts. Check the omission report before downloading. Original files can contain personal details and embedded metadata. A ZIP with older revisions may include text or images you later removed. Reimport assigns new IDs and local version numbers. It restores supported internal references without creating invitations, shared access, active jobs, reminders or pending proposals.

**Transfers** lists up to six temporary copies per account. Select the original files again to resume an interrupted upload. You can review a completed upload on another device. Saving a new project consumes the preview and returns a receipt that can be retried. After a cancelled download or failed destination, retry from the same entry. Remove the temporary copy when finished. It expires after 24 hours and is removed on subsequent service activity. Project changes and lost source access invalidate pending exports.

If a Box connection permits copies, the review screen can prepare a separate file proposal for projects with a saved note. Verify the folder, filename, selected options and file identity, then approve and create the copy. A lost reply prompts a destination check before any further action. The [Box sample](#trying-the-box-sample) only simulates delivery.

To check a completed delivery, open **Review & alerts → Results** on either device. Select the copy and choose **Check both files**. With the original connection still authorized, Carry compares the imported revision and the approved copy with the files in Box. It reports a changed original separately from a missing or changed copy. A check never repeats an upload. This read can transfer both files to the service.

For repeatable checks, run `node --test tests/portable.test.ts tests/submission.test.ts tests/box-files.test.ts tests/box-bindings.test.ts`. The [browser tests](../e2e/portable.spec.ts) exercise resumed upload, rendered PDF pages, cancellation and verified downloads. The [device test](../tests/native/portable.ts) uses the isolated handoff setup with a fresh development account.

## Capture, search and saved places

In an open signed-in workspace, choose **Quick capture** from navigation. On iPhone and iPad it also appears in **Note options**. Choose **Unfiled** to keep material private to your account or choose a project to create a note there. The first line, link or filename supplies a title when you leave it blank.

- Text and links work on each client. A file can be an existing photo, audio clip or document up to 8 MB. On Apple, **Ink** keeps the PencilKit drawing and its preview. On the web, **Sketch** saves a PNG. The Apple Photos picker may supply a compatible copy. For exact bytes choose the original in Files. To keep a scan or recording on an Apple device, use **Capture**. Before sending it, select a project and optionally choose **Attach to task**. The original assignment note stays in place.
- In **Files, camera & voice → Open a file**, review a short excerpt of a text file before sending. **Expand preview** shows up to 4,000 characters. **Save a copy to Files** preserves the whole file, and **Send to workspace** sends the whole file. If a local file is locked or incomplete, **Retry reading files** checks again without deleting anything. Other available files can still open.
- **Saved here** means the capture is waiting on this device. **Synced** means the service has a copy. A fresh sign-in needs a connection. A pending capture can outlive the tab in IndexedDB. Keep the same browser profile and avoid clearing site data while work is waiting. After a new sign-in, review the paused item before sending. An unfiled item stays out of project search, sharing and assistant input. The private inbox holds up to 500 items or 128 MB.
- On iPhone and iPad, choose **Search workspace → This device** or use **Find on this device** before signing in. Press ⇧⌘F with a keyboard. A device search checks active projects, tags, tasks and note text already here, including unsent drafts. If a draft exists, Carry searches its text in place of the saved version. Choose a paragraph match to return to those words. The query stays on this device. Switching to **Workspace** opens a separate search field. When offline access expires, reconnect before searching the account again.
- Use **Search workspace** for saved notes, files, projects, tags, links, tasks and comments. Existing transcript corrections are searchable when their source is available. Filter by project, date and archive status. Open a match in a file to see the exact words and version, then choose **Link task to passage**. A missing or disconnected reference shows recovery choices. Restore archived projects before editing.
- In a synced note, use **Save my place**. Choose a paragraph, select words, link an open question or task, and write down the current activity and next action. A task can supply its exact source passage. Each project has one shared place for its owner. Preview it on Home or under **Saved places**, then choose **Follow on this device**. A saved place carries no running timer.
- If the note changed, review the latest project. If a draft is waiting on this device, review it before following a different selection. Removing a note leaves its draft recoverable as a separate copy.

## Files and sources

Sign in and open **Files & sources** from a saved note or project. Choose a file and confirm the project before import. Local originals are limited to 8 MB per file and 256 MB per account. The service keeps the original separately from its preview and search text. Open an attached file to see its saved revision. **Add revision** keeps earlier citations in place. Downloads require access to that version. The project JSON lists the originals, while **Download original** or **Save original to Files** retrieves the actual bytes.

| File | What Carry can search |
| --- | --- |
| Text, Markdown | Lines and Markdown headings. Choose the encoding if automatic detection fails. |
| CSV | Column headings, rows and cells. The web comparison can match unique row keys. |
| PDF | Pages with embedded text. Pages without text are identified for a replacement or separate text copy. |
| Photo | Filename. Place a photo on a handwritten page and move it independently of the ink. |
| Audio | Filename. Open a supported recording for playback. |

Each upload is inspected in a separate process with bounded time and memory. File text can suggest an action for review. It cannot grant permission or send something externally. A Box connection is separate from these local imports.

### Comparing file revisions on iPhone and iPad

Open **Files & sources** and choose a file with two saved revisions. Choose **Compare revisions** to compare the selected version with the current one. When the current version is selected, the comparison opens the other most recently imported revision. For a CSV, choose a shared column that uniquely identifies each row in both versions. The comparison follows the row key and named values even after sorting or moving columns. Missing and repeated identifiers need a different selection. For documents, the comparison follows searchable text at each line or page number. Check the originals for scans, layout and shifted lines.

Choose **Open current passage** to create a task linked to that exact location. With an editable note in the same project, **Cite current value** opens the matched cell for review. You can also choose **Write a finding** in the source reader and select a cell, line, page or phrase. Add your own sentence to the draft. Save the note to send the paragraph and its citation to the workspace. A new file revision leaves the wording intact and sends changed evidence to Review.

### Trying the Box sample

Use the isolated development service for this exercise. Hosted accounts only offer configured Box connections. Open **Box sources** in Files & sources. The sample accounts use invented survey files and store simulated copies inside the test service. Select a source, enter its intended use and choose whether this project may prepare separate exports. Rename the sample or change it from 40 responses to 38, then refresh. A new revision keeps earlier file references available. Removing a connection ends future access and cancels unstarted exports. Copies already delivered remain in their destination.

### Preparing a live Box connection

Live access is off by default. The [Sprite connector](https://fly.io/sprites/ecosystem/) has a broad Box grant even for reads. Use dedicated test accounts and restrict the Sprite policy. The [Fly connector guide](https://docs.fly.io/sprites/sprites-2/connectors) explains connected, restricted and available entries. Only a connected entry can supply a gateway.

1. On the authorized Sprite, run `node scripts/box-connections.ts` privately. It prints one selector per distinct connected Box gateway. To identify each account, grant access to one connection at a time and record which selector appears. Keep selectors and bindings server-side. Discovery does not read any Box files.
2. Set `CARRY_BOX_BINDINGS` to a JSON array in the service environment. For each approved connection, specify `owner` (the Carry owner's UUID), `account` (Box user ID), `file` (Box file ID) and `connector` (the 64-character selector). All values are strings. A connection can grant one owner access to one selected file. Use a distinct Box account and selector for every row.
3. For separate copies, add both `folder` (Box folder ID) and `uploadRoute` (`/upload/files/content` for Fly, or a verified gateway-relative path ending in `/2.0/files/content` for versioned gateways). Omit both for read-only use in Carry. File and folder IDs are decimal strings. Never put the gateway address, access token or user credentials into the project.
4. Run `node scripts/box-connections.ts --check` with that environment. A successful check matches each selector to the Sprite inventory. It cannot verify a Box identity, route or permission. The adapter checks the account ID against [the current Box user](https://developer.box.com/reference/get-users-me/) before reading or writing. Verify [versioned downloads](https://developer.box.com/reference/get-files-id-content/), [folder lookup](https://developer.box.com/reference/get-folders-id-items/) and [new file creation](https://developer.box.com/reference/post-files-content/) with a separately authorized test file and destination before relying on the connection.

In **Files & sources → Box sources**, choose the approved account. With file inspection available, Carry checks the selected item and shows its name, revision and size before downloading it. Enter the intended use and confirm **Connect selected file**. If the item, revision or approved scope changes, check the file again before importing. Permission to make a separate copy is optional and each copy still needs review.

The array accepts up to 100 entries and 64 KiB. Invalid rows and duplicate assignments grant no access. Removing a binding disables its previous imports and unstarted copies on the next workspace request. If the provider removes access, refresh the source to detect it. After a permission change, remove the old connection and explicitly choose the new scope.

For scheduled reading on the account Sprite, put only the Box bindings in a private file called `box.env` beside the account database. Start the account service with that environment and set `CARRY_BOX_ENV_FILE` in the operator environment to the absolute **remote** path to the same file. The [dispatcher](../scripts/session-worker.ts) uses it only when the account service loads a session's approved source. Keep WorkOS settings separate. The personal worker receives only the selected text and planning inputs. Leave the setting unset for the sample.

For an existing single-account deployment, `CARRY_BOX_OWNER`, `CARRY_BOX_ACCOUNT` and `CARRY_BOX_FILE` still work when `CARRY_BOX_BINDINGS` is absent. Copies also need `CARRY_BOX_FOLDER` and `CARRY_BOX_UPLOAD_ROUTE`. Setting the array to `[]` disables this fallback. The [two-account checks](../tests/box-bindings.test.ts) use simulated gateways. Live verification remains open.

### Check a citation

In the document editor, select the exact words you want to support. Attach a citation, choose a project file, then select a keyed table cell or a passage. Carry records the version you saw and the version available when you save. A later change opens one review for that claim. It leaves your wording in place.

In **Review & alerts**, compare the cited and current readings. Edit just the selected wording and cite the new version, keep the original with an explanation, choose a new reference, remove the citation or defer the decision. When a file becomes unavailable, the comparison hides its contents. A changed heading, removed page, duplicate key or changed measurement unit needs review. Reordering rows with unique keys leaves a matching value intact.

## Feedback and sharing

In a saved note, open **Note options → Feedback & sharing**. Select the words to discuss or choose a full paragraph. Paste a question with its source, attribution and optional original date, or ask one yourself. A pasted name grants no access. Corrections retain earlier wording. Reattach a question after editing its quoted passage. Project exports include the thread’s history.

Use **Sharing** to find your own sharing address. To invite someone, paste their address and choose the project or note, role and expiry. Check the preview before sending. Invitations stay inside Carry. The recipient must sign in to the intended account and accept. These addresses are separate from test-account access codes.

| Role | Access |
| --- | --- |
| Viewer | Read included work. |
| Commenter | Also ask questions, post replies and correct their own messages. |
| Editor | Also revise paragraphs and resolve or reopen questions. The owner reviews competing edits. |
| Owner | Manage access, export or remove the project, and offer ownership to another account. |

The preview identifies the notes in scope. Later edits to those notes are visible. Other notes, connected services, unrelated files, personal inboxes and memory stay outside the invitation. Earlier versions, existing questions, linked file previews, original downloads and recordings require explicit choices. A person can leave a project. Owners can change roles, end access or withdraw invitations. Removing access cannot recall material already downloaded.

After the owner saves a page removal, an open web preview closes at the next access check. Choose **Return to note** to read the remaining pages. People with history access can still read earlier sheets. A file must also have been included in their invitation. Restoring a page does not add new file permissions to an existing invitation.

A participant needs a connection to open shared material. An unsent paragraph contains only the words they typed. Sending it checks the original membership and version again. If access ends, the author can recover their own wording from **Sharing**.

Ownership transfer needs a separate offer and explicit acceptance. The recipient receives the project, earlier versions, discussions and local files. A changed project needs a fresh offer. The former owner loses access on acceptance. Resolve outstanding reviews and separate any private, connected or mixed-history material first. Previous invitations, scheduled jobs and external permissions do not transfer.

## Review and alerts

In the development web app, save a note and open **Note options → Review & proposals**. Prepare a paragraph change, flag evidence or propose a date for an open task. Inspect the exact source and target. Approving a version leaves it waiting for execution. Applying a local change checks the original approval and permissions again. A changed proposal must be reviewed again. Use Activity to reverse a change while it is still reversible.

Alerts point to the same decision after it closes. Reading, dismissing or archiving an alert leaves the underlying task and decision alone. Deferring hides a decision from the next action and keeps it in Review. If a withdrawal is saved offline, wait for confirmation before assuming the pending action was cancelled. External delivery in the [service tests](../tests/decisions.test.ts) uses a simulated adapter. The [browser tests](../e2e/decisions.spec.ts) use local test accounts.

## Web and account service

Use Node.js 24.13 or later. In a fresh checkout, run these commands from the project root.

```sh
npm ci
npm run dev
```

The site starts at [127.0.0.1 on port 3000](http://127.0.0.1:3000). Open [sign-up](http://127.0.0.1:3000/signup) to create an empty test account. Save its one-time recovery code privately. Use the same login in a second profile. Signed-in documents live at `/app/<note-id>`. Browser profiles have separate device sessions. Tabs keep their own drafts.

The development server uses loopback accounts when no service origin is set. For a local production build, run `npm run build` and `CARRY_IDENTITY=development npm start` with no configured origin. Development accounts stay on that server. The [sample](preview.md) uses a separate database and pairing flow.

### Shared HTTPS service

Configure the deployment through private server settings. Use a WorkOS test environment for integration and register exactly `https://your-host.example/auth/callback` with the actual hostname. Configure the native builds with the same origin. The app selects its service at build time. People signing in need neither a Fly administrator login nor an invitation to use WorkOS.

| Setting | Purpose |
| --- | --- |
| `CARRY_ORIGIN` | Exact HTTPS origin, with no path or trailing slash. Route the original host through the HTTPS proxy. |
| `CARRY_APP_ENV` | Use `integration` with debug apps. Release builds use `release` with separate client identifiers, storage and callback routes. |
| `CARRY_IDENTITY` | Set to `workos` for the shared service. |
| `WORKOS_CLIENT_ID` and `WORKOS_API_KEY` | Server-side WorkOS credentials for the selected environment. Keep both out of client bundles and logs. |
| `CARRY_ACCOUNTS_DB` | Durable, private SQLite file with its own writable directory. The local default is `.carry/accounts.sqlite`. The preview uses `CARRY_DB` and defaults to `.carry/workspace.sqlite`. |

For local development Next.js can read ignored `.env.local`. Restrict access to the current user. Keep credentials out of source archives, browser variables and mobile configuration. Placing keys there alone leaves the default development login unchanged. A hosted service needs its own runtime settings.

On iPhone and iPad, **Sign in** opens a single system authentication session. The service starts [hosted AuthKit](https://workos.com/docs/authkit/hosted-ui) with `provider: 'authkit'`. Set the application name to Carry and configure [branding](https://workos.com/docs/authkit/branding), email, registration and recovery in the matching WorkOS environment. Keep Apple sign-in disabled. Enable [Google](https://workos.com/docs/integrations/google-oauth) there when available. The staging client may show WorkOS on Google’s consent page. Check app-owned credentials and branding before release. People using Carry never need dashboard access.

The registered HTTPS callback returns a short-lived ticket to `carrynotes-dev://signin` for integration or `carrynotes://signin` for release. Only the initiating app can exchange it with the matching device proof. Carry checks the verified WorkOS subject to open the workspace. An email address helps identify the destination and cannot merge accounts. Copying requires approval and preserves the on-device original. A valid Keychain session reopens the same workspace on launch. The service still checks access on refresh and enforces revocation and fresh verification for sensitive actions.

The service uses verified WorkOS identities and an expiring sign-in request. The browser receives an HTTP-only cookie. Carry keeps test identities and WorkOS identities separate. An optional, time-limited integration setting permits **existing** test logins during a migration. It cannot register new test users while WorkOS is active. Use [WorkOS testing guidance](https://workos.com/docs/authkit/testing) for provider checks.

A deployment bundle can be assembled with `npm run package:service -- <new-directory>`. Review the generated manifest, run `npm ci` and `npm run build` in that directory, then supply server settings at runtime. It contains the account service and website. The sample, device code, provisioning tools and operator secrets stay out. Keep data outside the versioned service directory. Verify signed-out reads are denied and check the provider callback before switching traffic.

### Optional text checks

In a workspace enabled for testing, open a saved note on iPhone, iPad or the web. Choose **Account & devices**. **Count saved text** requests a word and character count for the displayed revision. Only the saved text in the editor is eligible. A new revision, note removal, withdrawal of permission or loss of the requesting device’s access cancels a pending result. Closing the app or tab leaves the request pending. On a phone or tablet, the open panel checks for updates while a count is pending. **Check progress** refreshes it immediately. Use **Cancel count** to stop waiting. A running process may already have received its input.

The operator must enable checks for an individual test account. A grant alone never allocates a worker. The [dispatcher](../scripts/dispatch-count.ts) handles one request at a time. The [ledger command](../scripts/worker-ledger.ts) runs beside the account database and is only available over the operator channel. The web server has no route for granting access, selecting a worker, provisioning a Sprite or submitting a result. The [counter](../scripts/count-text.mjs) receives text, an opaque ticket and a time limit through standard input. It counts word segments and grapheme clusters, including spaces and punctuation in the character count. The worker stores only the ticket and counts for a retry.

For a local check use a disposable development account with invented text. Set `CARRY_CHECK_MODE=simulation`, `CARRY_WORKER_OWNER` to that account’s ID, and `CARRY_ACCOUNTS_DB` to the absolute path of the isolated test store. Supply a future UTC date and time in `CARRY_SPRITE_WINDOW_END`. For the simulation set `CARRY_SPRITE_LIMIT`, `CARRY_SPRITE_CENTS` and `CARRY_SPRITE_TOTAL_CENTS` to 1. Run these commands in the operator shell, outside the browser and app builds.

1. Run `node scripts/text-worker.ts --grant`. Reopen the saved note and choose **Simulate text count**.
2. Run `node scripts/text-worker.ts --dispatch`. This runs a separate local process. No Fly access is involved. Check **Recent jobs** for the revision and result.
3. Run `node scripts/text-worker.ts --withdraw` to stop new requests and invalidate pending results.

A live run needs explicit deployment and spending authorization, an approved test account, a private worker slot and a separate signed-in Fly CLI. Use `CARRY_CHECK_MODE=private` only with an approved slot count, per-worker and total budget in cents, and end time. The operator also sets `CARRY_FLY_ORG` to the CLI organization, `CARRY_SPRITE_ORG` to the provider’s organization identifier, `CARRY_ACCOUNT_SERVICE` to the account service name, and `CARRY_SERVICE_DIR` and `CARRY_ACCOUNTS_DB` to the remote release directory and database path. Keep the provider login entirely outside the service. Never reuse a simulation assignment for a live worker.

A dispatch may sleep, wait for capacity or need another authorized attempt. It never configures a recurring schedule. Withdrawal does not delete a Sprite. Retire its assignment, verify the provider name and binding, remove only the authorized worker, then confirm removal in the ledger. A slot remains reserved until confirmation. A retired reservation still counts toward its budget window. [Fly spend limits](https://docs.fly.io/sprites/sprites-2/spend-limits) are periodic estimates and exclude some charges. Check the actual balance independently.

### Preparing a session

With worker access for the account, open **Work sessions** on any client and choose **Enable scheduling**. Import a brief with readable text. Choose **New session**, select a project and an exact file revision, describe what you want to finish and pick a duration. Request it now or choose a preparation time. This is the time to start preparing. The actual work session can happen later.

On an iPhone or iPad with **Workspace Sprite** access, **Prepare later** sets the earliest start. Pick a time within 30 days and before scheduling access ends. If the time passes while the form is open, choose a new time or turn off **Prepare later** to request work now.

The Sprite can prepare the brief while both apps are closed. A sleeping Sprite needs a wake before work can start. The request itself sets no device alarm or Fly wake. Open **Work sessions** to see the requested time and refresh the result. **Box checked** records when the service finished a plan after checking its linked Box revision. To check a result from either device, open **Review & alerts** and choose the plan under **Review**.

Choose **Open source passage** to read the cited lines. **Open saved version** shows the file as Carry received it. **Verify original** checks that saved revision. It leaves the Box file, tasks, dates and reminders unchanged. To look for a newer revision, return to **Box sources**.

Open a connected brief under **Box sources** and choose **Prepare a session**. **Use the latest Box revision** permits one check for a newer version of that file at preparation time. Without that permission, a changed file puts preparation on hold. Neither choice changes a note, a deadline or an external file.

If Carry imports a new version, open **Compare revisions** in the result. When an open task cites a changed passage, choose **Review task** under the matching difference. Check both passages before using the new one. Lines and pages can shift. Keep the task title, edit it or choose **Use revised wording** for a short passage. **Update task** asks for confirmation before Carry checks Box again and moves that task’s citation. A changed title also appears on the linked calendar entry. Dates, reminders, notes and other tasks stay unchanged. If the original passage was removed, use the earlier link to inspect it. If the workspace changed during review, reopen the comparison before deciding.

If the deadline changes and the cited requirement stays identical on the same line or page, choose **Review task source**. Check the passage and both versions. **Update source only** keeps the title, note, saved day and reminders. If the calendar still offers **Undo last change**, refreshing the matching citation preserves that option. Keep the plan and link the existing task to review the suggested deadline separately.

The running service checks the next saved request for the authorized workspace. Both the native integration server and the [packaged service startup hook](../instrumentation.ts) call [restoreWorkspaceSessions](../lib/carry/preparation-run.ts) on startup. The packaged hook runs only on the Node.js integration service with a current workspace grant and an existing account database at an absolute path. A signed-in device also checks for due work when it syncs, including when the note list is unchanged. A sleeping Sprite needs a separate [provider wake](https://docs.fly.io/sprites/sprites-2/automations) to process requests. On a resumed process, a pending timer checks wall time at least every 15 seconds while the event loop is running. It cannot wake a sleeping machine. Preparation still verifies consent, the file revision and the active grant before starting.

The [workspace operator command](../scripts/workspace-session.ts) is limited to a configured WorkOS integration on a Sprite. Set `CARRY_WORKSPACE_PREPARATION` privately to a JSON object containing the authorized Carry `owner` UUID, a fresh `binding` UUID, the exact HTTPS `origin`, the window end `until` in Unix milliseconds and the verified service limit `ceilingCents`. Use the same account database and connector settings for the service and command. Set `CARRY_WORKER_OWNER` to the matching owner for the command. Run `--grant` to make scheduling available, `--dispatch` for one due request after waking the service or `--withdraw` to stop pending work. The user enables scheduling separately. This command cannot provision infrastructure or set a spending limit.

The [reader](../lib/carry/brief.ts) uses the selected text and the goal to divide the time into reading, work and review. It looks for explicit English deadline labels with an ISO or written calendar date. It can miss deadlines, especially in a scan, unusual layout or unsupported language. A possible date links to the original words. Check the time and zone there. Ambiguous, incomplete, past or conflicting dates require clarification. **Keep plan** keeps a session in Results. **Return to review** reverses that choice. To create a task, open the cited passage and enter a title and date separately. No calendar entry, alarm, message or outside write is created by preparing or keeping a plan.

The private dispatcher needs the same operator settings and budget described under [text checks](#optional-text-checks). Session grants are independent. For an isolated exercise, use a new simulation account, the simulation settings above and the following steps.

1. Run `node scripts/session-worker.ts --grant`. Reopen the workspace, enable scheduling and request a session.
2. Run `node scripts/session-worker.ts --wait`. This process waits for the next eligible request and handles at most one. It must stay running. Closing a client leaves the request intact. Use `--dispatch` to check once without waiting. A due time alone cannot start a stopped operator process. No recurring infrastructure is installed by these commands.
3. Close the clients, let the operator finish, and reopen **Review**. Check the project, source, timestamp and proposed steps. **Activity & usage** shows attempts, connector checks, payload and checkpoint bytes, the worker limit and measured processing time when available. This excludes network protocol overhead and startup. For a private worker, run `node scripts/session-worker.ts --usage` with the same operator settings to check for a late usage estimate before retirement. Missing estimates stay unavailable. A later reading covers the worker as a whole. Provider charges are settled separately.
4. Cancel a second request or turn off scheduling. Wait for confirmation before relying on cancellation. A worker may have received its input already. An unavailable worker or capacity stop needs a deliberate retry. A changed file requires a fresh request. Requests expire at the earlier of the grant end and 24 hours after their scheduled time.
5. Run `node scripts/session-worker.ts --withdraw` to revoke the grant. For live workers follow the separate retirement and removal steps above.

In a hosted test, a temporary WorkOS account requested a plan using an invented Markdown brief, then closed all clients. A private Sprite prepared a linked deadline and the client reopened it for review. The same worker later resumed for a sample Box file and reported that the deadline was missing. Both requests completed once. The test operator withdrew access and removed the worker afterwards. This exercise used a running dispatcher and simulated Box data.

Before keeping or reopening a plan based on Box, or making a project task from it, Carry checks the selected file with the provider again. An unavailable provider leaves the review open. A changed file puts the request on hold. Open **Work sessions**, choose the held request and select **Refresh Box source**. Compare the revisions, then use **Review new request** to check the goal, duration and current file. Confirm a new preparation time to send the request. The first attempt remains visible in its original session.

The account service stores the authorized checkpoint and one outcome per request. The private worker receives text, the goal, the duration, the local date and opaque attempt data through standard input. It leaves a random marker on its disk. A new attempt rechecks permission before recovering a checkpoint.

On iPhone and iPad, open **Review** and choose the prepared plan. Open its source passage before deciding. After **Keep plan**, find it again under **Results** on either device. Use **Related note** to select a note in the same project, then **Add project task** to link the goal and exact passage. You can also leave the note field empty.

If an open task already cites the revised Box file, choose **Link existing task** under the kept plan and confirm its title. Carry checks the file again and links the same task without changing its note, dates or reminders. **Open linked task passage** shows the requirement. In the calendar draft, **Check original passage** shows the source of the suggested date.

For an already scheduled task, choose **Revised deadline in Box** to open the date passage. **Review deadline change** shows both dates and the existing reminder offsets. Confirm the new day to move the deadline and its reminders together. Carry checks the Box version and current task again before saving. The start time, duration and related note stay in place. Use Calendar for timed deadlines, different time zones or work that no longer fits. Pending edits must sync before you can apply a suggested change.

Choose **Schedule task** to open a calendar draft with the planned duration. Choose **Use suggested date** to include the proposed all-day deadline in the original time zone. Review the time, deadline and reminders, then save and confirm. The plan shows whether the schedule is waiting to sync or saved to the workspace. Below each reminder, **Scheduled here** shows the time this device accepted, including adjustments for quiet hours. Choose **Reminders on this iPhone** or **Reminders on this iPad** to check local delivery. When reminders are muted, limited to the inbox or assigned elsewhere, open **Delivery preferences** to review those choices. A scheduled request cannot confirm that a banner appeared or a sound played.

Choose **Open in Focus** on the scheduled task. You can use the scheduled duration, open the passage or transfer the timer to your other signed-in device. The timer keeps the original passage location. Reopening a source requires current access. Finishing a timer leaves the task open until you mark it complete.

The [integration exercise](../tests/native/preparation.ts) uses an isolated simulation. A simulated Box connection cannot establish live provider access.

## Apple builds

The universal SwiftUI project targets iOS and iPadOS 17 or later. The project was built with Xcode 26.2. Open [Carry.xcodeproj](../apple/Carry.xcodeproj) and select the **Carry** scheme. The checked-in project is generated from [project.yml](../apple/project.yml) with XcodeGen 2.44.1. After changing the project definition, run `xcodegen generate --spec apple/project.yml`.

The standard app lets you open a supported document from Files or paste into Capture. To build with Carry in the system share sheet, generate the project with `xcodegen generate --spec apple/with-share.yml` instead. The [share extension](../apple/Share/ShareViewController.swift) is embedded in Carry. Provision both targets with the [same App Group](../apple/with-share.yml) for the chosen build configuration. On a team without this entitlement use the standard project. Open Carry once before sharing. The extension saves one item on the device. Review it in Capture before sending it to an account, project or task. Regenerate from the standard spec to return to the default configuration.

Use the dedicated **Carry Product Phone** and **Carry Product iPad** simulators. Update **Carry** in place for UI, notification, hosted sign-in and sync checks. Both **Carry** and **Handoff** target the same app. Set `CARRY_ORIGIN` to the authorized HTTPS service, use approved test accounts and choose a signed-out simulator for the sign-in entry check. Preserve existing notes, sessions and settings. Never erase either simulator or reset the app for a test.

```sh
xcodebuild test -project apple/Carry.xcodeproj -scheme Handoff \
  -configuration Debug -destination "platform=iOS Simulator,id=$CARRY_RECOVERY_PHONE" \
  CARRY_ORIGIN="$CARRY_ORIGIN" -parallel-testing-enabled NO -collect-test-diagnostics never \
  -only-testing:CarryHandoffTests/HandoffTests/testOneHostedSignInEntry
```

Keep test material out of build reports. On hardware select your signing team, set `CARRY_ORIGIN` to the authorized HTTPS origin and build for the chosen device. Debug builds use `app.carrynotes.workspace.dev` and `carrynotes-dev`. The release identifiers drop the development suffix. Without a service origin a physical Apple build can still write locally.

## Keeping edits safe

The [request schema](../contracts/v1/request.schema.json), [note schema](../contracts/v1/note.schema.json), [operation examples](../contracts/v1/examples.json) and [mixed note](../contracts/v1/mixed.json) describe version 1. The service validates each request and checks the session's owner. Names are display values. A retry uses the original operation and payload. Receipt lookup lasts seven days. The service retains its replay ledger after this window. Refresh the scoped snapshot before retrying an older save. Revision history is paged in groups of 25.

A [PencilKit](https://developer.apple.com/documentation/pencilkit) sheet has a stable ID, a revision stamp, a rank, paper and an editable drawing in 768 × 1024 page coordinates. A 1152 × 1536 PNG makes the same sheet readable on other clients. Original strokes reach device storage before preview generation. A stale render cannot replace a newer sheet. Saves carry changed sheets only. Separate pages merge. Two edits to the same page go to Review, which offers a copy with distinct page IDs. A subsequent stroke or keystroke during a save gets its own operation.

On Apple, saving records the exact request locally before sending. If a preview is still rendering, Apple stores the requested drawing and prepares that version separately from any newer stroke. While the same session is active, the app checks access and retries up to three queued saves per refresh. A local guest note moves into an account only as an explicit copy.

Signing out hides the workspace. When the original owner signs back in, a save from the previous session waits for a choice. **Resume save** sends the original request with its existing operation ID. Anything typed or drawn afterwards stays in a separate draft. **Discard** asks for confirmation before removing the local changes. A version the service has already received stays available. The same choices apply on the web and to older queues whose original session cannot be identified.

A note can have 100 sheets including removed ones. Each encoded drawing and preview is limited to 6,000,000 characters. The signed-in request limit is 12,000,000 bytes. A dense page or large batch can reach the request limit first. Large resumable notebooks and offline browser launch are pending. Keep device storage and browser site data until the service acknowledges the work.

## Automated checks

```sh
npm run typecheck
node scripts/write-contracts.ts
npm test
npm run build
npx playwright install chromium --only-shell
npx playwright install webkit firefox
npm run test:e2e
```

Use `node scripts/write-contracts.ts --write` only when intentionally regenerating the two schemas. Playwright starts an isolated production server with in-memory account and preview databases. The [closed-tab test](../e2e/text-checks.spec.ts) uses a separate loopback server with a disposable SQLite file so its test dispatcher can read the same queue. Partner responses in local tests are simulated. Run the native checks above separately.

### Recovery across clients

The [simulator recovery project](../apple/recovery.yml) enrolls disposable accounts through the real development service. It targets loopback only. The regular Carry project uses hosted AuthKit and never contains the [recovery enrollment code](../apple/Recovery/Enrollment.swift).

For the [Apple recovery check](../tests/native/apple-recovery.ts) use a dedicated writable `TEST_DERIVED_DATA` directory, two booted simulators named `Carry Product Phone` and `Carry Product iPad` and their corresponding `CARRY_RECOVERY_PHONE` and `CARRY_RECOVERY_PAD` identifiers. Export the variables and set `DEVELOPER_DIR` to your Xcode developer directory. Keep ports 42772 and 42773 free. The check runs XCTest directly with isolated on-disk notebooks and a temporary credential store. It exercises the Apple clients and the shared API without installing Carry or launching a browser. It cannot verify hosted authentication or Keychain persistence on hardware.

```sh
xcodegen generate --spec apple/recovery.yml --project "$TEST_DERIVED_DATA"
xcodebuild build-for-testing -project "$TEST_DERIVED_DATA/CarryRecovery.xcodeproj" \
  -scheme LocalRecovery -configuration Debug -destination "platform=iOS Simulator,id=$CARRY_RECOVERY_PHONE" \
  -derivedDataPath "$TEST_DERIVED_DATA"
export CARRY_RECOVERY_PRODUCTS="$TEST_DERIVED_DATA/Build/Products/Debug-iphonesimulator"
node tests/native/apple-recovery.ts
node tests/native/apple-recovery.ts calendar
node tests/native/apple-recovery.ts focus
node tests/native/apple-recovery.ts spare
```

Run the same Apple recovery command with `scale` for the [large sample workspace](../tests/native/large-workspace.ts), `latency` for 60 alternating saves or `constrained` for that same workload with simulated transfer times. The [test relay](../tests/native/relay.ts) adds 300 ms round trip and a delay per raw JSON body for 1 Mbps down and 256 kbps up. It leaves device network settings alone. Each timing line reports the count, median, 95th percentile and maximum in milliseconds. Peer time runs from the service version timestamp to the foreground model update. These checks exclude screen rendering.

For the longer [timer check](../tests/native/focus-duration.ts), use the dedicated iPad simulator named `Carry Product iPad` and run `node tests/native/focus-duration.ts` with the recovery products unchanged. The host measures 25 minutes of work and a one-minute configured long break across six short-lived simulator processes. Simulators cannot establish physical lock-screen or background delivery behavior.

For tests that require a loopback service or direct fixture access, reuse **Carry Test** (`app.carrynotes.workspace.test`, `carrynotes-test`) on that same pair. This is the only separate app. The simulator-only build has no hosted login. Each independent run gets a private directory and Keychain entry. Cold launches, upgrades and account changes in that run reuse both. Only the ordinary app registers the hosted callback and receives system delivery. Keep the two builds in different derived data directories.

```sh
export CARRY_RECOVERY_XCTESTRUN="$(find "$TEST_DERIVED_DATA/Build/Products" -maxdepth 1 -name 'LocalRecovery_*.xctestrun' -print -quit)"
node tests/native/tool-ui.ts
node tests/native/study.ts
```

For the [offline study check](../apple/RecoveryTests/OfflineSessionTests.swift) run `node tests/native/apple-recovery.ts offline`. The check interrupts a login-state migration in the isolated test directory, then reopens the notebook without a connection. Reminder checks cover the saved request. Check delivery on a device separately. Run `node --test tests/native/apple-relay.test.ts` separately from the recovery runner so the local service ports are free.

The [handwriting task handoff](../tests/native/task-ink-ui.ts) uses the same isolated service. Run `node tests/native/task-ink-ui.ts`. It creates a note on iPhone and two handwritten sheets on iPad, links a task to part of the second sheet and follows the link after a refresh on iPhone. The [service checks](../tests/ink-tasks.test.ts) cover privacy, revision changes, project copies and editable ZIP imports.

Run `node tests/native/ink-search-ui.ts` with the same isolated service to check [handwriting search across notebooks](../apple/CarryHandoffTests/InkSearchHandoff.swift). Xcode compiles a temporary Mac helper that draws an invented word with PencilKit. The iPad reads the strokes with Vision and saves a corrected line. The iPhone uses the paragraph to find the source sheet. The service checks the original page version and location, one note revision and zero workspace search requests.

The [PDF export check](../apple/CarryUITests/StudyExportTests.swift) uses regular Carry signed out on dedicated Apple simulators. Put a fictional two-page `River chart.pdf` in local Files, or start with it already pinned on page two with the margin note `Chart at noon`. Use an empty destination for `Marked River chart.pdf`. The check cancels the clean preview and saves the marked copy. In an independent viewer, check that the entire chart is visible, the margin note is below the second page and the original is unchanged.

For the [Files preview check](../apple/CarryUITests/LocalFileTests.swift), put a fictional UTF-8 file called `Carry Brook Shoreline.txt` in the dedicated simulator’s local Files folder. Repeat `Bank 12 at first light.` and a newline 18,000 times. Run the test in signed-out Carry. It expands and collapses the preview, reopens the local copy after a restart and checks that no sending action is available. The [label check](../apple/CarryUITests/PaperLabelTests.swift) uses a new draft, fits an edited label, undoes and redoes the change and opens its PDF preview after relaunch.

For the [isolated upload check](../tests/native/upload-release-ui.ts), run `node tests/native/upload-release-ui.ts` with the simulator pair and local recovery bundle. The test supplies an invented file, interrupts a transfer, cancels the first release dialog and confirms the second. It checks storage after release, compares all original bytes after an explicit retry and verifies that Ask Carry on the iPad can find the saved note while the unfiled capture stays out of its results.

For the [PDF citation handoff](../apple/CarryHandoffTests/PDFCitationHandoff.swift), run `node tests/native/pdf-citation-ui.ts`. The local service stores an invented two-page PDF. The iPad finds a passage, adds a private margin note, cancels an attachment and then confirms the link. The iPhone opens the linked area. Check the file digest and the absence of the private note. The [scoped sharing test](../tests/sharing.test.ts) separately checks file permissions and hidden coordinates.

Use `node tests/native/pdf-revision-ui.ts` for the [changed PDF check](../tests/native/pdf-revision-ui.ts). An inserted contents page moves the cited passage to page three. Both simulators compare it with the original page two and return to the earlier citation. The iPad copies a private margin note to the new version. The iPhone receives only the document and its quotation.

The [paragraph history check](../tests/native/paragraph-history-ui.ts) uses the same isolated setup. Run `node tests/native/paragraph-history-ui.ts`. The iPhone edits one paragraph and takes an earlier version of another. It cancels a preview, applies a change, undoes and redoes it, then relaunches. The iPad checks the accepted text before and after the phone saves.

For the [device search check](../tests/native/device-search-ui.ts), run `node tests/native/device-search-ui.ts`. It checks search isolation across a relaunch, including that local terms never reach workspace search.

The [in-place upgrade check](../tests/native/apple-upgrade.ts) needs the previous simulator build’s unmodified `.xctestrun` and sibling `Debug-iphonesimulator` directory as well as the new products. Point `CARRY_PREVIOUS_XCTESTRUN` to that previous file, leave `CARRY_RECOVERY_XCTESTRUN` on the new build and run `node tests/native/apple-upgrade.ts`. Use this before installing the newer test app. The check refuses a downgrade, compares stored files during installation, closes the local service for an offline relaunch and compares queued edits with accepted revisions. It uses only Carry Test. Physical upgrades and distribution signatures require separate checks.

The [register check](../tests/native/tool-ui.ts) saves a preview on iPhone, reviews it on iPad and checks the result on iPhone. The [study check](../tests/native/study.ts) imports an invented PDF into its own store before opening it beside a new draft.

For the separate browser-inclusive UI checks, generate the same recovery project, then follow the steps below.

Use the isolated app. These checks enter invented notes, change account state and stop the app between stages. The [test relay](../tests/native/relay.ts) listens only on loopback. It can block delivery or drop a response after a real commit. The hosted service contains no failure switches. Local test databases and runner logs belong in private, disposable storage. The native runner removes typing activities from its text logs. Xcode’s own result bundles may still contain input, screenshots and recordings. Use invented data only.

1. Run `npm run build` and install the Chromium browser used by Playwright. Keep loopback ports 42772 and 42773 free. Set `DEVELOPER_DIR` to your Xcode developer directory.
2. Use the same dedicated simulators and export the identifiers, products and `CARRY_RECOVERY_XCTESTRUN` as above. The local Handoff tests run inside the `LocalRecovery` scheme.
3. Start a new run for each independent scenario. Never point the runner at a personal device.

```sh
npm run test:recovery
```

To exercise the system file picker, run `node tests/native/picker.ts iPhone` or `node tests/native/picker.ts iPad` in a new Carry Test run on the corresponding simulator. Use a disposable Files location with no personal storage accounts. The [picker check](../tests/native/picker.ts) saves a generated ZIP, removes the service copy, selects the saved archive, imports it into a new project and compares both notes after restart. The generated ZIP stays in the virtual device's storage.

To check a [first iPad drawing](../tests/native/guest-ink.ts), use the dedicated iPad simulator and the loopback Handoff build from steps 1 and 2. Run `node tests/native/guest-ink.ts` by itself. It occupies port 42773, counts connection attempts and closes them without receiving any request data. The test uses simulated touch to draw two strokes on the first blank note, reopens it, moves one stroke, checks undo and redo and opens the note a third time. It compares the drawing and the preview saved on disk. There is no account setup or device radio change.

For a [local save interruption](../tests/native/local-save.ts), use a new Carry Test run on the dedicated Apple simulators. Follow steps 1 and 2 above, then run `node tests/native/local-save.ts`. The runner writes an invented draft on each simulator, makes that draft’s folder read-only, checks that the earlier file survives and restores write access before tapping **Retry local save**. It checks the saved text, cursor and timestamp after a cold launch. The same test blocks a second stroke and verifies that retry restores both the editable drawing and its updated PNG through a restart. This scenario needs no account service.

For the [iPhone upgrade](../tests/native/upgrade.ts), set the current Handoff build as in step 2. Use a new run and two trusted Carry Test builds that use the same run directory layout and distinct service inputs. Run `node tests/native/upgrade.ts "$PREVIOUS_SERVICE_DIRECTORY" "$PREVIOUS_HANDOFF_XCTESTRUN"`. The test checks an unconfirmed save while replacing the service, then installs the current app over the older one. Confirm the moved paragraph keeps its ID and the removed paragraph is recoverable as a separate note.

For an Apple-only check with Carry Test and the isolated development service, run `node tests/native/source-session-ui.ts`. It uses an invented sample CSV, a simulated worker and two launches of the preparation program with the apps closed. It checks an intervening file change, a linked task, a fresh request and reading the result on the other device. Live Box and private Sprite verification are separate.

Run `node tests/native/source-finding-ui.ts` to check a saved finding through two sample corrections. Run `node tests/native/session-task-ui.ts` to take a simulated plan from review to a linked task, schedule and timer transfer. Run `node tests/native/box-copy-ui.ts` to preview, approve and independently recheck a separate sample copy. These exercises use invented data and a loopback service on the dedicated simulators.

Start a new isolated run with `node tests/native/preparation.ts` to request a session on iPhone, stop all clients, check the returned date on iPad, reopen on iPhone and finish on web. This exercise requires compatible clients with Work sessions.

To test worker controls separately, use the same setup with a new isolated run and run `node tests/native/text-checks.ts` instead of the recovery command. The [count check](../tests/native/text-checks.ts) uses a temporary account and a local counter. It delays an iPad progress reply until after cancellation and verifies that the old reply cannot undo that decision. It also checks cancellation from iPhone, the result on the Apple apps and browser and persistence through a service restart. It does not allocate a Sprite.

The [recovery test](../tests/native/recovery.ts) compares the seven revisions received by every client, including an edit during an unconfirmed save and a human decision after a conflict. The [two-account check](../tests/native/isolation.ts) runs with `node tests/native/isolation.ts`. It exercises guest consent, refused uploads, rotation, revocation, switching users and pending edits. For an [upgrade check](../tests/native/upgrade.ts), run `node tests/native/upgrade.ts "$EARLIER_PACKAGE"` with the trusted, previously built service directory and a new Carry Test run. It reloads the web app against a newer build while keeping the same local database. A moved paragraph receives the correct edit and a removed one can be recovered as a separate note. To test an Apple app upgrade too, add the path to an older, trusted Carry Test `.xctestrun` with the same loopback relay and run directory layout. Keep its original build products next to it. The runner checks the installed app versions and the device listed on the receipt. A save from before build 10 waits for confirmation. Newer queued saves can retry on the same enrolled device.

In a new isolated run on the iPhone and iPad simulators, run `node tests/native/pages.ts` for the [two-page conflict check](../tests/native/pages.ts). The test disconnects the phone, changes separate pages and then changes the same sheet. It repeats the copy decision after a service restart, edits both notes independently and compares the native drawings and browser previews. These are simulated touch gestures.

For hosted sign-in use the main Carry app with its HTTPS origin. Run `node --test tests/native/sign-in.ts tests/access.test.ts tests/accounts.test.ts` and `CarryTests/SignInTests` for local checks. On signed-out simulators, `HandoffTests/testOneHostedSignInEntry` checks the single entry and `HandoffTests/testOpenAndCancelHostedSignIn` checks cancellation and retry. `SignInHandoff/testConfirmBeforeCopyAndReturnToOriginal` requires two disposable staging identities. Verify the hosted page, email recovery, Google when enabled, automatic return, draft confirmation, relaunch, sign-out and reopening a synced note on a physical iPhone and iPad before claiming device support for this flow.

For [removed-page recovery](../tests/native/sheet-labels.ts), start a new isolated run on both Apple simulators. Run `node tests/native/sheet-labels.ts` after the builds above. Create a new run for this test since its relay uses the same two ports as the other recovery checks. An iPhone note receives two iPad sheets, a browser edit, an iPhone edit, a lasso move and a label per sheet. The relay withholds the receipt for removing one page. The test checks the iPad’s remaining sheet after a cold launch, compares the replayed write and receipt after a service restart, edits the visible label on iPhone and restores the first page on iPhone. It compares the original drawings, rendered sheets and all nine revisions.

For [capture and place handoff](../tests/native/navigation.ts), run `node tests/native/navigation.ts` with a development service build and a new isolated run on both Apple simulators. The runner holds the phone at one section while the browser advances another. It checks a new session, three service restarts and a tablet capture filed on iPhone. The Box source is a local sample. The [browser capture tests](../e2e/captures.spec.ts) and [navigation tests](../e2e/navigation.spec.ts) cover a lost acknowledgement, unfiled originals, simultaneous filing, archive and permission changes.

For [decision handoff](../tests/native/decisions.ts), run `node tests/native/decisions.ts` with the local Handoff build and a new isolated run. The relay interrupts the simulated iPhone after the tablet approves a proposed edit. The test requires an archived alert to reopen its recorded outcome, one withdrawal across a cold launch and an unchanged note on the Apple apps and browser.

For [structured document handoff](../tests/native/mixed.ts), start a new guest run on the dedicated simulators and the local Handoff build. Run `node tests/native/mixed.ts`. The test compares the original drawings, section payloads, attached question, project filing and restored version across the Apple apps and browser. The legacy file reference in this test checks preservation of its metadata only.

### Handwriting checks

The local Apple suite includes a labeled notebook, a relaunch and an independent comparison of the stored page IDs, order, active sheet, previews and original drawing data. For a disconnected guest run, use the first iPad drawing check with the local service unavailable. Never point a personal device at the disposable service.

The grid test puts two short strokes across grid intersections. Run the [alignment check](../tests/native/grid.ts) on the attachments exported from each Apple result separately. Use the original screenshots from the synthetic test. It measures the position of each stroke relative to the printed lines, the change in scale, movement on both axes and the return to the initial page geometry. Use `--position` with the current UI test to compare both marks after changing pages and reopening the app. Each must return within two pixels on both axes.

```sh
xcrun xcresulttool export attachments --path "$TABLET_RESULT" --output-path "$TABLET_ATTACHMENTS"
node tests/native/grid.ts "$TABLET_ATTACHMENTS" --position
xcrun xcresulttool export attachments --path "$PHONE_RESULT" --output-path "$PHONE_ATTACHMENTS"
node tests/native/grid.ts "$PHONE_ATTACHMENTS" --position
```

Use Command–equals to zoom in, Command–minus to zoom out and Command–0 to fit the sheet. On a reused iOS 26.2 simulator, the first synthesized key could be lost even in a two-button test with no canvas. The simulator setup sends an unmodified left arrow on an empty sheet before drawing. The first Command–Z must remove one stroke. Record any missed shortcut and the keyboard configuration on that simulator. Check the first hardware shortcut in each orientation on the physical device. The iPad test recovered varying force samples. Verify the actual Pencil model, palm rejection and hardware shortcuts separately.

### Isolated Apple storage test

**Carry QA** is a temporary installation of Carry for device testing. The two icons use the same editor. QA keeps a separate guest store and points to an unreachable account service so testing never requires opening a person’s signed-in workspace. Use **Carry** for everyday notes. Removing Carry QA also removes its local test drafts.

On a paired development device, set `CARRY_QA_TEAM` and `CARRY_QA_DEVICE` privately to your Apple development team and device UDID. Install the project’s Node dependencies first. With Xcode and XcodeGen available, `zsh tests/native/apple-device/run.zsh` provisions the separate test app. It needs a spare development app slot. The script verifies the guest-only test address, separate callback, app ID and signed test host before running. It leaves the regular app alone.

The script first runs the [submission tests](../tests/submission.test.ts) to generate an editable archive and two PDFs from invented material. Seven separate launches exercise interrupted text, drawing, document, proposal and capture writes, retry, selection, timestamp, original strokes, preview, paper labels, linked questions, tables, undo, file protection and exclusion from backup. The fifth and sixth launches recover a participant’s own proposed paragraph, a queued drawing and an original CSV from an isolated account file. A guest and a different account cannot read these items. A mismatched receipt must leave the capture queue intact. The seventh launch checks that Apple PDFKit opens both files, reads the table and multilingual text, and finds the private comment only in the annotated copy. It checks the ZIP against the original and rejects a changed copy with the same filename and length. This uses the app’s file reader inside its own container. The system file picker needs a separate check. Each launch checks that camera, microphone and notification access are absent without requesting them. A temporary write restriction is confined to the QA app’s test storage. The test uses invented content and generated strokes. It leaves connectivity settings alone. Verify actual Pencil input, cold launch in airplane mode and physical controls separately.

The eighth launch runs a [PencilKit rendering check](../tests/native/apple-device/DeviceCanvas.swift). Install the Chromium binary for Playwright first. To run only this check, use `zsh tests/native/apple-device/run.zsh --canvas-only`. The test loads a generated sheet in the QA view, checks Pencil-only and optional touch modes, performs undo and redo, and captures only the drawing viewport. The pixel check measures two marks across zoom, pan, wide and compact layouts and a return to the fitted page. These programmed size and input changes leave physical rotation, hardware keys, pressure and palm rejection for a hands-on check.

For a hands-on check, use a fresh QA installation on a test iPad. Keep the first page local and handwrite an invented example without typing. Reopen it, move existing ink with the lasso and close the app. Run `zsh tests/native/apple-device/run.zsh --ink-receipt` to check only this test page. The [on-device check](../tests/native/apple-device/DeviceInkReceipt.swift) needs a saved drawing and preview in the QA guest store. It compares the selected page and strokes between two processes and transforms a copy in memory. It reports aggregate counts without transferring the drawing. A guest-only test with Wi-Fi enabled establishes local persistence. Confirm radio state separately for an airplane-mode trial.

### Signed build report

Use a fresh build of each app, its matching full test results and a clean [service package](../scripts/package-service.ts) with dependencies installed and the production build complete. Set `CARRY_ORIGIN` to the actual HTTPS origin. Keep the provider key on the service. Use a new output path and store the report privately.

```sh
CARRY_APP_ENV=integration CARRY_IDENTITY=workos \
CARRY_WORKOS_CALLBACK="$CARRY_ORIGIN/auth/callback" \
npm run check:release -- --apple "$SIGNED_APP" \
  --service "$SERVICE_PACKAGE" --iPhone "$PHONE_RESULT" --iPad "$TABLET_RESULT" \
  --output "$BUILD_REPORT"
```

The [check](../scripts/verify-release.ts) verifies the Apple package signature, identifier, callback scheme, service origin, document schema, versions and service source digest. It matches Xcode case names against all native application tests, then reruns schema, trace, type, service and browser checks. The suite check expects one XCTestCase class per source file. Keep the separate handoff runs out of these result bundles. Failed, skipped or flaky checks block the report. For release configuration use `CARRY_APP_ENV=release`, distribution identities and the release test results. A passing integration report establishes build consistency. Hardware, live provider access and distribution approval require separate evidence.
