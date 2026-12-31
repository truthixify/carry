# Workspace preview

[Start Carry](../README.md#try-the-workspace) · [Product specification](spec.md)

After starting the development server, open [the sample](http://127.0.0.1:3000/preview). Each browser profile starts with its own copy until you pair it. The [desktop](images/workspace.png) and [phone](images/phone-layout.png) screenshots show fictional work in Chromium. The sample uses a separate cookie and database from the [account workspace](development.md).

The sample consists of two isolated spaces. Methods thesis contains a draft, a fictional supervisor’s question, an [assignment brief](../samples/assignment-brief.txt) and a [survey table](../samples/survey-responses.csv). Field notes provides a separate [guide](../samples/field-guide.txt) and [observation table](../samples/bird-counts.csv). Search, history, open questions and local drafts belong to the active space.

The browser and a Next.js service share the work. SQLite holds accepted changes. A text rule locates an instruction in the brief and links it to the section with an open question. Choose **Why this passage?** to see the reason. Open a source to check the exact line or row. The local setup works without external accounts or cloud jobs.

## Private Sprite preview

The hosted preview runs the service and its sample files on one [private Fly.io Sprite](https://docs.fly.io/sprites/concepts/services). The database lives on its durable disk. Local installations keep separate copies. Use fictional work in both.

1. Open the same private HTTPS address on both devices. The original hosted preview opens at its root. Current local builds use `/preview`. Choose **Sign in with Fly.io** if prompted. Only the owning organization's admins can get through. The first page load may wake the Sprite.
2. On the computer, choose a section and source. Wait for **Synced**, then choose **Connect device → Create pairing code**.
3. In a fresh browser on the phone, choose **Connect device → Enter a code**. The code works once for five minutes. It gives this browser access to all spaces in the paired workspace. Signing in to Fly alone leaves each browser with its own sample.
4. Check the selected section, edit a passage on the phone and choose **Save to workspace**. On the computer, check **Activity** for the section and source. Revisit the tab or select **Check again** if checks have paused.

Fly can suspend the service between requests. There are no scheduled jobs. Availability depends on the owner's credit and [Sprite spend limit](https://docs.fly.io/sprites/sprites-2/spend-limits).

## Try a phone

On one computer, use separate browser profiles or normal and private windows. Tabs in one profile share a device identity. An iOS simulator on the same Mac can use the computer’s loopback address.

For two physical devices, use a trusted private network with fictional content only. Build the production bundle and bind it to the computer’s private network address. Replace the example address with the address of your computer.

```sh
npm run build
CARRY_PREVIEW=1 npx next start --hostname 192.168.1.25 --port 3000
```

Open the same address and port on both devices, for example `http://192.168.1.25:3000/preview`. Create the pairing code from that address. A loopback address on a phone points to the phone itself. This preview uses ordinary HTTP on a local network. Keep the server off the public internet. Stop it with Control+C.

Use **Devices** to check the last connection or disconnect another browser. A connected device has access to every space in this sample account. Revocation takes effect at the next service request. It cannot clear a remote browser’s existing local data.

## Where work lives

| Status | What it means |
| --- | --- |
| Saved here | This browser has a local draft. Choose **Save to workspace** to send it. Other tabs in this profile may also have a copy. |
| Syncing | A save or reading position is awaiting confirmation. If a save response is lost, the same edit can be retried without a second revision. |
| Review needed | Another save changed this paragraph. Compare the current text with your wording and the original. Continue editing to combine both, or discard your local version after confirmation. |
| Synced | The service acknowledged the current work. Other connected clients check for changes while the page is visible and active. |
| Paused | After five idle minutes Carry stops polling. Return to the tab, scroll, type or tap to check for changes. |
| Offline | An open editor can keep a local draft. A submitted edit waiting for confirmation retries when this space is open and connected. A fresh page load requires the server. |

Select the status to inspect pending work or check the last connection. The server keeps the 30 most recent activity entries per space. The reading position is the selected section. Editing a different paragraph preserves independent changes.

The default database is `.carry/workspace.sqlite`. Set `CARRY_DB` to use a different database. Local edits use browser storage scoped to the account, device and space. Clearing site data can erase unsent edits. Session cookies expire after 30 days. Losing access to every paired browser can leave the server copy inaccessible through the app. This is a development preview without production sign-in, backup or retention controls.

## Optional Box import

The built-in examples work without Box. Fly's connector discovery listed Box as available on the private Sprite. No Box account is linked. Only simulated responses have been used to test file imports.

1. On an authorized Sprite, use a Box sample account and a connector restricted to the intended files. Confirm the intended connected account and gateway using [Fly’s connector discovery instructions](https://docs.fly.io/sprites/sprites-2/connectors). Keep credentials and detailed connector output out of logs.
2. Prepare a UTF-8 text brief and CSV table, each at most 64 KiB, with the structure of the sample files. The brief needs a line about “incomplete responses” and the table needs a “Usable responses” row. Keep files under 501 rows and tables at 12 columns or fewer.
3. In **Methods thesis**, open a source, choose **Link Box sources** and create a single-use import code. This is separate from device pairing. Run `npm run box:import` on the same Sprite as the service with the same database. Supply the code and the two approved file IDs at the prompts. Never pass a token to the browser.
4. The importer reads [file metadata](https://developer.box.com/reference/get-files-id) and requests the [specific file version](https://developer.box.com/reference/get-files-id-content) through the discovered gateway. The importer replaces both references together only after validation. It does not write back to Box. If either file is unavailable, check the connector, access, file IDs and format before trying again.
5. Verify each filename, Box revision and highlighted passage on both devices. These are snapshots. Later Box changes and permission revocation do not automatically update or remove imported material.

## Reproduce the checks

After `npm ci`, run the following from the project directory.

```sh
npm run typecheck
npm test
npm run build
npx playwright install chromium --only-shell
npx playwright install webkit
npm run test:e2e
```

The service tests exercise SQLite, source selection, missing files, access boundaries, replay and simulated Box responses. The browser tests start the production build with an isolated in-memory database on port 42771. Set `CARRY_TEST_PORT` if that port is in use. The tests use independent browser contexts and mobile viewports. A simulated outage interrupts a save, and a separate test drops the server response after acceptance.

A phone-sized browser test only covers the browser. The native builds use the account service. The sample pairing flow has no native counterpart, offline launch, voice integration, remote scheduling or live source-change monitoring.
