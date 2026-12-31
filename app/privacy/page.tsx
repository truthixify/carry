import { SiteFooter, SiteHeader } from '../components/public';

import { siteMetadata } from '../public-meta';
export function generateMetadata() {
  return siteMetadata('/privacy','Privacy · Carry','Understand drafts on this device, synced notes, shared access and what is kept.');
}
export default function Privacy() {
  return <div className="site"><SiteHeader /><main id="main" className="reading">
    <h1>Where your notes live</h1>
    <h2>On this device</h2>
    <p>Carry uses a session for account access. This browser keeps drafts while you write and retries submitted changes. Unsent work belongs to this browser and can be lost if you remove its data. On a shared computer, finish syncing, discard any local copies you no longer need and sign out.</p>
    <h2>In the workspace</h2>
    <p>The service stores your account, connected devices, saved text, original handwriting, page previews, earlier revisions and unresolved edits. You can check history, download the text of a note and revoke a device in your workspace. A disconnected device can still have its own local copy until it reconnects.</p>
    <h2>Files and transfers</h2>
    <p>Carry stores selected originals, derived text and previews with your project. Reviewing an import sends the selected files to your account. Temporary uploads and exports can be resumed by your signed-in devices. Remove them in Transfers or let them expire after 24 hours. The service clears expired copies when it next handles workspace activity.</p>
    <p>A clean submission excludes private notes, comments, recordings and guest details by default. Check original files and older versions before sharing an editable ZIP. A downloaded file or a separate copy sent to an approved destination can remain there after you remove access in Carry.</p>
    <h2>Recording, handwriting and files</h2>
    <p>Apple builds and the signed-in web workspace ask for microphone or camera permission when you choose to record, scan or take a photo. Get permission from people before recording them. Recordings and photos made in the browser stay on that device until you send or discard them. An interruption can leave a partial recording to review. Speech processing is unavailable in this build. Sending it to a workspace uploads the selected bytes. Downloaded and exported files may remain on the devices that received them.</p>
    <p>Apple’s optional handwriting search uses the device to read visible notebook pages. Suggestions clear when the search closes. A paragraph you insert and its page position can sync like your other edits.</p>
    <p>Importing a file makes a copy. A connector can use the access you grant to its selected folder. An external write requires a separate confirmation. The Box sample is a simulation and cannot modify a Box account.</p>
    <h2>Optional text checks</h2>
    <p>On enabled test accounts, you can ask a private Fly.io worker to count the words and characters in a saved revision. Carry sends only the saved editor text for that check. The worker keeps a ticket and counts for retries. The workspace records the result beside the revision. Cancellation stops a pending result from appearing. Processing may already have started. Simulated checks stay on the test system.</p>
    <h2>Work sessions</h2>
    <p>When you enable scheduling and request a plan, Carry can process the selected brief’s readable text, your goal, session length and local date after you close the app. The account service stores the request, progress and proposal. A private worker keeps a random marker for recovery. Simulations stay on the test system. Turning scheduling off stops pending work once the service confirms the change. Processing may already have started.</p>
    <h2>Account access</h2>
    <p>WorkOS handles sign-in when configured. Invite-only tests and local development use separate accounts. Carry stores a protected passphrase and a one-way digest of the recovery code and invitation. Test builds are for invented material. Removing a note from the workspace does not permanently erase its revision history.</p>
    <p>The workspace does not send your notes to a transcription, search or AI provider. The isolated coursework preview uses its own files and storage.</p>
    <h2>Support and removal</h2>
    <p>The <a href="/contact">support form</a> sends the category and message you enter to the service operator. Keep your private reference to read any reply. Don’t include notes, sign-in codes or passwords. The service removes requests after 30 days on its next support check.</p>
    <p>You can <a href="/delete-account">request account deletion</a> from a browser. Closing a session or uninstalling the app leaves your saved account in place.</p>
    </main><SiteFooter /></div>;
}
