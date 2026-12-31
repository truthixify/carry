# Your data in Carry

On iPhone or iPad open **Account & devices → Account & data**. Check **Sync** before exporting or removing anything. A change saved only on one device cannot be recovered from the service if you lose that device. A check mark in Review can still mean a decision needs another person's action.

## Download a personal copy

Choose **Download my data**. Select the projects you own and decide whether to include earlier note revisions, recordings and unfiled captures. Include a project only if you want all its private notes and tool histories. Earlier versions can include text you later removed. Restore an archived or trashed project before including it.

Carry asks for another sign-in when the last verification is more than five minutes old. Use the same account. The extra check never moves your draft or changes the account open on the device. A new version, access withdrawal or expired copy can stop an unfinished download. Refresh the selection before trying again.

Review the counts and omissions and choose **Save ZIP to Files**. Each ZIP is limited to 32 MB compressed. Divide large selections into smaller groups. The ZIP is **unencrypted**. Anyone with a copy can read its contents. Keep it private and inspect attachments before opening.

- Open **Read me.txt** to find your notes and originals. The numbered folders avoid using untrusted attachment names as paths.
- **Account.json** holds your profile, device labels, memory controls and selected inbox captures. **inventory.json** lists the project records, file sizes, SHA-256 digests, exclusions and creation time.
- **project.json** contains saved note versions, annotations and citations, tool history, calendar, available focus records, study work and decision states. Each written page has a PNG preview and editable PencilKit data. The selected originals keep their bytes. Unavailable files are reported.
- Use the individual editable project export for importing a project. The personal download is for reading and independent inspection.

## Delete your account

1. Open **Account & devices → Account & data → Delete account**. If you want to keep anything, finish syncing and download a copy first. Finish any ownership transfers before you continue.
2. Choose **Verify account**. Sign in again to the same account and review the updated totals. You can cancel here without losing work. If the workspace changes before you finish, review the changes and verify again.
3. Select **Delete all projects I own, including shared projects**. Choose **Permanently delete account** once. The decision cannot be undone. Signing out or disconnecting a file provider alone never deletes an account.
4. From the signed-out screen choose **Deletion status**. Keep the private reference somewhere safe. Carry stores it on the requesting device before submitting. After an interruption use **Check deletion status**. If no completed deletion is found, reconnect and check again before making another request.

After confirmation, Carry closes the workspace and ends account access for all devices. Owned projects, shares, unsent workspace drafts, reminders, recordings, source copies, scheduled work and prepared exports are removed from active use. The app clears that workspace's local copies, including other windows. Drafts from before sign-in and separate accounts stay intact. A new sign-up starts without the old work. Other people's projects, accepted independent copies, files exported elsewhere and originals held by connected services remain under their respective owners' control.

An offline device can still have a copy. An enrolled device that was disconnected during deletion locks on loss of access and checks for removal on reconnection. It only clears files after positive confirmation for its own account. A previous sign-out, expired session, lost device or a device outside the 90-day check period can leave an inaccessible copy. Erase private downloads separately when disposing of a device.

| Receipt item | Target for review after confirmation | Meaning |
| --- | --- | --- |
| Workspace | Immediately | Account access, shares, dispatch and active service data have ended. |
| Sign-in provider | 24 hours | A separate identity may need provider cleanup. Re-enrolling with the same identity can retain it for the new empty account. |
| Remote storage and search | 7 days | Retired workers and prior index entries stay excluded while removal is checked. |
| Backups | 30 days | Recovery records preserve the deletion. Older copies require rotation and verified disposal. |

These are review targets. A missed date does not establish erasure. Pending work, failed attempts and explicitly retained identities are shown separately. The status reference expires after 90 days. A restricted follow-up record can remain longer for unresolved cleanup. A shared sign-in directory needs administrator review. Check [Apple’s account deletion guidance](https://developer.apple.com/support/offering-account-deletion-in-your-app/) for a distribution candidate.

Keep your private deletion reference safe. For 90 days you can open **Help & service status → Deletion status** on iPhone or iPad and enter it, including after reinstalling Carry. The lookup works while signed out. Anyone with this reference can see the cleanup status. It does not identify the account, restore access or clear the viewing device. Choose **Clear reference** when finished.

## Help requests

The optional [support form](development.md#help-and-service-status) shows the exact message before sending. Anyone who has its private reference can read a reply, including after account deletion. Carry stores a digest of the reference on the service. Support requests are separate from account data. Removing a workspace clears its saved references on that device. The service stops returning a report after 30 days and clears expired entries during subsequent support processing. A locked app requires you to save the reference yourself.

## Where copies live

**Find handwriting** uses Apple Vision on the device. Queries and proposed readings stay in the open search. Closing it, leaving the app or losing access clears the results. **Copy corrected text** puts only the selected text on this device’s clipboard for up to two minutes. A paragraph you insert becomes a normal draft in its source notebook. Saving that draft sends the approved text and its page location with the note.

**Link PDF page** can attach the full project PDF to the draft. Saving sends the quotation, its location and the attachment reference. Selecting text alone does not upload a PDF from Files. A note reader can see quoted words even without file permission. Editable downloads keep the quotation and the files you include. The shortcut to the highlighted area is available in the synced note.

**Save marked PDF** includes all your highlights, drawings and margin notes on that PDF, including pages outside the current view. The preview shows the copy that will go to Files. **Save original PDF** leaves out everything you added in Carry. Both keep the original and your editable marks separate on this device. A copy saved outside Carry remains there after you delete the source or leave the account.

An editable `.carryink` file contains original strokes and any text boxes you chose to include. Keep it in a private location. Anyone with a copy can open and change it. Removing the note or the account leaves copies you saved to Files or sent to someone else in their original locations.

| Location and purpose | Who can use it | Retention, withdrawal and recovery |
| --- | --- | --- |
| Guest notes, pending edits, captures, local recordings and window positions | This device. Account storage is separate from guest drafts. | Until removed on the device. Signing out locks account work. Reopening the same account can recover unsent changes. A different account cannot accept them. |
| Offline packs and temporary uploads | The enrolled device and its owner | The offline access check lasts at most 24 hours. Incomplete uploads expire after 24 hours. A disconnected device may keep bytes until it reconnects or is cleared. |
| Projects, versions, originals, drawings, annotations, tools, answers and schedules | Owner. Shared users see only the access granted to them. | Retained with the project. Archive and Trash are reversible. Permanent removal deletes owned material. An accepted copy in another project belongs to that project. |
| Original paragraphs kept when combining your edits | Only the signed-in owner can retrieve the private proposal from History. Shared history and project exports include accepted versions. | The private wording is available in the original project. Permanent note or account deletion removes it. Ownership transfer discards the private proposal. |
| Pending reviews, operation receipts, stops and worker progress | The responsible account and the service | Kept for review, retry and recovery. A stopped task cannot resume through a superseded worker. Removing a project can leave identifiers to prevent replay. |
| Identity, enrolled devices, reminders and delivery routes | Signed-in account and the responsible providers | Carry sessions last at most seven days. Signing out or revoking ends service access and removes that device's service routes. Check a disconnected device for previously armed alerts. |
| Speech and project memory | Owner and an explicitly connected processor | Voice turns use the chosen expiry. Delete recordings and forget memories separately. A transcript saved as note text remains part of the note. Withdrawal excludes a memory before remote deletion is confirmed. |
| Visitor questions, project guests and feedback | Published information or the specific invitation scope. Each visitor sees only their own replies. | Remove guests or withdraw publication. Visitor questions use the earlier agreed expiry. Personal copies omit participant conversations and credentials. |
| Linked files and approved exports | Owner and the connected provider | Revocation blocks access to the linked original. The provider controls originals and copies on its own system. Files you saved or sent elsewhere require separate removal. |
| Project transfers and temporary account ZIPs | Owner. The personal ZIP also requires the preparing session. | Project transfers expire after 24 hours. The personal ZIP expires within ten minutes and is normally discarded after download. Changes to the owner revision invalidate it. Expired bytes are cleaned during service activity. |
| Support cases and account removal references | Holder of the private reference and authorized support staff | Support status lasts 30 days. The removal receipt lasts 90 days. Operator follow-up, providers and existing backups can need separate cleanup. |
| Recovery journal, when enabled | Authorized operator with the separate key and current journal | Captures a base and accepted changes. Rotate and retire previous copies under the deployment's retention policy. A deployment with no journal cannot provide journal recovery. |

## Operator follow-up

Use [the cleanup command](../scripts/removal.ts) only in the authorized service environment. Set `CARRY_ACCOUNTS_DB` to the absolute path of the existing private store. Use the same journal and key configuration as the service if recovery protection is active. Never put job IDs, user references, paths, names or authorization values in public logs.

- `node scripts/removal.ts pending` lists opaque job IDs, pending categories, states and review dates. `node scripts/removal.ts check "$JOB"` checks the redacted receipt. An operator job ID and a user's receipt reference are different.
- Only a WorkOS directory dedicated to Carry may set `CARRY_REMOVAL_WORKOS_CLIENT_ID` equal to its configured client ID. Leave it unset in shared environments. With that explicit configuration the service attempts the exact verified identity after confirmation. `node scripts/removal.ts retry-identity "$JOB"` retries an outstanding request. It cannot delete a newly enrolled identity. Check shared directory policy separately.
- Reconcile the retired workers through the provider, verify their storage is gone and release the corresponding reservations. Confirm index removal with the authorized original connection. For backups, rotate the current protected series and verify older copies and keys have been retired in every location.
- After verified destruction, `node scripts/removal.ts workers "$JOB" "$RECORD_DIGEST"` or `node scripts/removal.ts backups "$JOB" "$RECORD_DIGEST"` records the lowercase SHA-256 digest of the private evidence record. Neither command performs the provider operation. Unconfirmed work stays pending. An outstanding reservation still counts toward capacity through the approved period.

## Operator recovery

The optional [recovery command](../scripts/recover-store.ts) operates on stopped, authorized account storage. It is disabled on ordinary installations. Use a private directory on a protected volume. Supply a separate owner-only file containing 32 random bytes. Keep the journal in independently recoverable storage with SQLite locking and rollback-journal support. Never put the key, database, archive, original documents or operator output in a public repository.

1. Stop all writers. Back up the existing database and verify compatibility. A protected store uses format 2. Keep a compatible service binary for rollback. The database and key files must be private to the current operator. The journal path must be new.
2. Run `node scripts/recover-store.ts protect "$PRIMARY" "$JOURNAL" "$KEY_FILE"`. Start only authorized service and worker processes with `CARRY_RECOVERY_LOG` and `CARRY_RECOVERY_KEY_FILE` set to those absolute paths. Every protected writer must use the Carry database transaction interface. Protect applies to one account database and all its owners.
3. Record the latest accepted receipt in a separate trusted location at cutover. With dispatch stopped, use `node scripts/recover-store.ts head "$PRIMARY" "$JOURNAL" "$KEY_FILE"` to compare the journal position and seal. If the latest accepted position is unknown or the log is incomplete, keep access closed. An older disconnected copy cannot establish which changes came later.
4. In isolation run `node scripts/recover-store.ts recover "$NEW_FILE" "$JOURNAL" "$KEY_FILE" "$SEAL"`. Use a new output path. Compare the returned inventory, operation digest, decisions, withdrawals, removals, checkpoints and originals with the current authorized records. Carry refuses to open an unverified restored database.
5. Only after verifying the result and stopping the old service, run `node scripts/recover-store.ts admit "$NEW_FILE" "$JOURNAL" "$KEY_FILE" "$INVENTORY_DIGEST"` with the verified **after** digest. This advances the journal and prevents the former primary from writing. Previous logins end. Old invitations, worker assignments, queued deliveries, connected sources and push routes require review. Check external outcomes before allowing any retry. After access resumes, sign in again and inspect approved work.
6. Rotate an existing protected database that predates the removal record tables before the updated service opens it. To rotate offline, run `node scripts/recover-store.ts rotate "$PRIMARY" "$NEW_JOURNAL" "$NEW_KEY_FILE" "$JOURNAL" "$KEY_FILE"`. Verify the new checkpoint and update the operator paths. The retired log cannot be used through the recovery command. Remove old copies and keys from every authorized backup location under the operator's retention policy. These commands do not schedule rotation or erase remote backups.

The journal uses [SQLite attached transactions](https://www.sqlite.org/lang_attach.html) and [SQLite changesets](https://www.sqlite.org/sessionintro.html). It uses rollback journals for both files. A recovery rehearsal must include the complete log, current consent and removal decisions, room for the compacted database and enough memory for a snapshot. The [isolated checks](../tests/recovery-store.test.ts) use invented accounts. Capacity, durability, live provider cleanup and physical-device recovery need separate verification on each deployment.
