import { notFound } from 'next/navigation';
import { ArrowRight, BookOpen, FileText, Monitor, Smartphone, Tablet } from 'lucide-react';
import { FirstStep, Guide } from '../components/public';
import { siteMetadata } from '../public-meta';

const pages={
  features:{title:'One notebook, from class to hand-in.',intro:'Write a line in a lecture, check it against the reading and turn it into a paragraph at your desk.',topic:'Features',view:Features},
  platforms:{title:'Where you can use Carry.',intro:'Start in a browser. If you already have a development build, sign in to the same service to open your saved work.',topic:'Platforms',view:Platforms},
  get:{title:'Get Carry.',intro:'The web workspace opens here, with no phone or download required. The mobile apps are available to development testers only.',topic:'Access & installation',view:Get},
  accessibility:{title:'Ways to work.',intro:'Use the keyboard, a pointer, touch or Apple Pencil. Keep the controls you need close and put the rest away.',topic:'Accessibility',view:Accessibility},
  terms:{title:'Using the test service.',intro:'Carry is in development. Use invented material and keep independent copies of anything you need.',topic:'Terms',view:Terms},
  'delete-account':{title:'Delete your Carry account.',intro:'Start from any browser, even if you have already uninstalled the app. You’ll verify your identity before confirming removal.',topic:'Account & data',view:DeleteAccount},
};
type Path={params:Promise<{guide:string}>};
function info(key:string) {
  if(!Object.hasOwn(pages,key)) notFound();
  return pages[key as keyof typeof pages];
}
export async function generateMetadata({params}:Path) {
  const {guide}=await params;
  const page=info(guide);
  return siteMetadata('/'+guide,page.topic+' · Carry',page.intro);
}
export default async function Page({params}:Path) {
  const {title,intro,topic,view:View}=info((await params).guide);
  return <Guide title={title} intro={intro} topic={topic}><View/></Guide>;
}

function Features() {
  return <>
    <section className="feature-paper">
      <div>
        <h2>Make room for handwriting.</h2>
        <p>On iPad, a new page fills the screen. Pick a favorite pen, sketch a diagram and bookmark the part you want to revisit. The page picker keeps the rest of the notebook within reach.</p>
        <p>Use Find handwriting to read a line on your device. Check the suggestion against the original before adding it to your document. Your pen strokes stay editable.</p>
        <a href="/platforms">Compare devices <ArrowRight/></a>
      </div>
      <figure>
        <img src="/writing-ipad.png" width="2064" height="2752" alt="A ruled page in Carry on iPad with a pen toolbar above the writing area."/>
        <figcaption>Writing view · iPad development build</figcaption>
      </figure>
    </section>
    <section className="guide-pair">
      <div><BookOpen/><h2>Keep the source close.</h2>
        <p>File a reading in the same space as your notes. On iPad, pin a PDF beside your draft, mark a passage and insert a quotation with the page number.</p></div>
      <div><FileText/><h2>Hand in a copy.</h2>
        <p>Review what goes into the finished PDF. Leave comments out or include them for feedback. Save a separate editable ZIP to restore the project later.</p></div>
    </section>
    <h2>Save at your own pace.</h2>
    <p>“Saved here” means the draft is on this device. Save it to the workspace and wait for confirmation before switching devices. If edits overlap, compare them or keep a separate copy.</p>
    <FirstStep/>
  </>;
}

const platforms=[
  {name:'Web',icon:Monitor,access:'Open in your browser',body:'Write and organize documents, review shared changes, read handwritten sheets and export assignments. Use a current browser with JavaScript and site storage enabled.'},
  {name:'iPad',icon:Tablet,access:'iPadOS 17 or later · Development build',body:'Write with Apple Pencil or touch, arrange labels and diagrams, and use a PDF beside your notes. Pencil shortcuts depend on your hardware.'},
  {name:'iPhone',icon:Smartphone,access:'iOS 17 or later · Development build',body:'Start with a typed note, switch to a sheet, scan a page or keep a voice clip. Camera and microphone access are optional.'},
];
function Platforms() {
  return <>
    <div className="platform-list">{platforms.map(({icon:Icon,name,body,access})=>
      <section key={name}><Icon/><h2>{name}</h2><div><strong>{access}</strong><p>{body}</p></div></section>)}</div>
    <div className="site-actions"><a className="btn primary" href="/get">Installation guide <ArrowRight/></a><a href="/app">Use the web app</a></div>
  </>;
}

function Get() {
  return <>
    <FirstStep/>
    <h2>Browser</h2>
    <p>Open Carry in a current Chrome, Safari or Firefox browser. Start a note, import a file or create a space. The first visit and account sign-in need a connection. If an update is available, save your changes before reloading the page.</p>
    <h2>iPhone and iPad</h2>
    <p>There is no public App Store or TestFlight link. The development build needs iOS or iPadOS 17 or later and provisioning by the development team. If a build expires, keep it installed and ask the person who set it up for an in-place update. Uninstalling can erase local drafts.</p>
    <h2>If your link has expired</h2>
    <p>Use the <a href="/app">browser workspace</a> for saved work. Browser access can’t recover unsent notes from another device. <a href="/contact">Ask for installation help</a> before resetting a device or clearing site data.</p>
  </>;
}

function Accessibility() {
  return <>
    <h2>In the browser</h2>
    <p>Press Tab to follow links and controls, Shift + Tab to go back and Escape to close a dialog. On macOS, Option + Tab can include links when Tab alone skips them. The first link skips navigation. Use browser zoom to enlarge the page. Carry follows your system preference for dark mode and reduced motion.</p>
    <h2>On Apple devices</h2>
    <p>Choose Back on a sheet to type. The hand button turns on finger drawing. Find the ruler, tool switching and magnification under Drawing tools. You can use those controls without a Pencil gesture.</p>
    <p>With an external keyboard, use Command + N for a new note, Shift + Command + F to search your workspace, and Option + Command + 1 or 2 for the draft or its reference.</p>
    <h2>Known limits</h2>
    <p>A page of ink or a scanned document can lack readable text. Add a typed description or check on-device recognition before sharing. Full screen-reader and physical input testing is in progress.</p>
    <p><a href="/contact">Report an accessibility barrier</a> with the device, control and action you were trying. Leave out the note itself.</p>
  </>;
}

function Terms() {
  return <>
    <h2>Before you use Carry</h2>
    <p>This development service is for testing. Features can change and access can end. Export a copy before relying on work for a class or deadline. Keep personal records and confidential material out of the test service.</p>
    <h2>Recording and sharing</h2>
    <p>Use work you have permission to bring into the workspace. Ask everyone involved before recording. Check recipients, files and permissions before sharing. Anyone who already downloaded a copy may keep it after you revoke access.</p>
    <h2>Connected services</h2>
    <p>Connecting another service is optional. Review its consent screen and destination. A file sent outside Carry is managed by that service. A sample connection is limited to invented test data.</p>
    <h2>Leaving</h2>
    <p>Use Import &amp; export for editable project copies. Review <a href="/privacy">where your data stays</a> and <a href="/delete-account">request deletion</a> when you’re ready. For access problems, <a href="/contact">contact support</a>.</p>
  </>;
}

function DeleteAccount() {
  return <>
    <div className="site-actions"><a href="/account/removal" className="btn primary">Start a deletion request <ArrowRight/></a><a href="/account/status">Check a reference</a></div>
    <h2>Before you confirm</h2>
    <p>Save unsent changes on each device. Download anything you want to keep through Import &amp; export. Review open invitations, shared projects, guest access and work waiting for a decision.</p>
    <h2>What happens to your work</h2>
    <p>Removal covers the Carry account, its saved work, connected device access and pending requests. Uninstalling or signing out alone leaves that account in place. Copies already downloaded or sent to another service stay there. Offline devices can retain drafts until they reconnect or their storage is cleared.</p>
    <h2>Can’t sign in?</h2>
    <p>Use <a href="/login?next=%2Faccount%2Fremoval">account recovery</a> or <a href="/contact">ask for help</a>. A support message alone can’t authorize deletion. Never send a password or recovery code.</p>
  </>;
}
