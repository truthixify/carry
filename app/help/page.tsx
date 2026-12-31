import { SiteFooter, SiteHeader } from '../components/public';

import { siteMetadata } from '../public-meta';
export function generateMetadata() {
  return siteMetadata('/help','Help · Carry','Start a note, recover a draft, restore access and export a copy of your work.');
}
export default function Help() {
  return <div className="site"><SiteHeader /><main id="main" className="reading">
    <h1>Using Carry</h1>
    <h2>Start an original note</h2>
    <p><a href="/signup">Create an account</a> or <a href="/login">sign in</a>. Choose Write a note, or open a plain text or Markdown file. Choose a space, then save to your workspace. This creates an editable copy and leaves your file alone.</p>
    <h2>Write by hand</h2>
    <p>On iPad, start a new note on paper or choose Write in an existing one. Use Apple Pencil, or tap the hand to draw with a finger. Choose Back to return to your keyboard notes. Both belong to the same document. The cloud button saves your pages to the workspace after sign-in.</p>
    <p>Open the menu to change paper, view typed text, hide the tools or share a PDF. Tap the page count to rename, reorder or restore a sheet. On the web, open the page preview to read or enlarge it. Typing beside a page keeps its original strokes editable on Apple devices.</p>
    <h2>Open it somewhere else</h2>
    <p>Wait for Synced. Sign in to the same Carry service on another device and open the note. Bookmark its address to return directly. Your note address opens in your own account. Use Sharing to grant another person access to selected work.</p>
    <h2>Bring in a folder or submit an assignment</h2>
    <p>Open Import &amp; export. Choose files or a folder, review the mapping and confirm a new project. Transfers lets you resume after an interruption. Select the same original files if asked.</p>
    <p>For a submission, choose Export, check the saved revision and preview the PDF. Turn on comments for an annotated copy. For editable notes and original handwriting, save an editable ZIP. Keep an unchanged copy for restoration. Files edited elsewhere can be imported as a new folder.</p>
    <p>Check the list of omissions and included files before saving. Original files may contain personal information. You can retry a cancelled download, then remove the temporary copy from Transfers.</p>
    <h2>Recover a draft</h2>
    <p>Saved here means your browser holds the draft. Save to workspace sends it to Carry. If the connection drops during a save, return with the same browser and account to retry. Keep site data until your work is synced. A new browser page needs a connection.</p>
    <p>When two versions overlap, open Review to keep one or make a copy. You can also combine competing text edits. History shows earlier accepted versions.</p>
    <h2>Restore account access</h2>
    <p>Choose Continue with WorkOS to sign in or recover access. Use the same account on each device. Earlier test accounts have separate workspaces. If that option is available, choose Use an existing test account and enter your username and passphrase or use your saved recovery code.</p>
    <h2>Device availability</h2>
    <p>The browser workspace is available here. Native iPhone and iPad apps are development builds. There are no public store downloads yet.</p>
    <p>Check <a href="/get">installation and updates</a> for each device. If you see a broken installation link, return here and use the browser workspace.</p>
    <h2>Get help with an account</h2>
    <p>Use the <a href="/contact">support form</a> if sign-in is unavailable. To remove an account, start a <a href="/delete-account">deletion request</a> from a browser. No installed app is required.</p>
    <a className="btn primary" href="/app">Open my workspace</a>
    </main><SiteFooter /></div>;
}
