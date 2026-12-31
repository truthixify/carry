import { ArrowRight, FilePenLine, History, PanelsTopLeft } from 'lucide-react';
import { SiteHeader, SiteFooter } from './components/public';

import { siteMetadata } from './public-meta';

export function generateMetadata() {
  return siteMetadata('/','Carry · Pick up where you left off','Write in the margins, keep your sources close and continue the same note across devices.');
}

function Notebook() {
  return <div className="book-art" aria-hidden="true">
    <div className="book-back"><span /></div>
    <div className="sheet">
      <div className="sheet-heading"><span>Field journal</span><span>07</span></div>
      <div className="sheet-view" />
      <div className="sheet-title">The valley at dawn</div>
      <span className="sheet-words">The mist settled between the hills.<br />At sunrise, <mark>the lake turned gold.</mark></span>
      <div className="rule" /><div className="rule" /><div className="rule short" />
    </div>
    <div className="paperclip" />
    <div className="pencil"><span /></div>
    <div className="margin-note">Come back to<br />this passage
      <svg viewBox="0 0 104 55" fill="none"><path d="M101 2Q98 43 12 40M23 28 7 40l16 11" stroke="currentColor" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round"/></svg>
    </div>
  </div>;
}

export default function Home() {
  return <div className="site">
    <SiteHeader />
    <main id="main">
      <section className="site-intro" aria-labelledby="intro">
        <div className="site-copy">
          <h1 id="intro">Pick up where<br />you <em>left off.</em></h1>
          <p>Write on your iPad, add a source on your laptop and pick up the same note on your phone.</p>
          <div className="site-actions">
            <a className="btn primary" href="/signup">Start writing <ArrowRight /></a>
            <a href="/app">Open workspace</a>
          </div>
        </div>
        <Notebook />
      </section>
      <section className="site-steps" aria-labelledby="how">
        <h2 id="how">How it works</h2>
        <div>
          <article><FilePenLine /><h3>Start with a note</h3><p>Open a blank page or bring in a text file. Give each project its own space.</p></article>
          <article><PanelsTopLeft /><h3>Continue on another device</h3><p>See what’s saved here and what’s synced. Sign in to open the latest accepted revision.</p></article>
          <article><History /><h3>Keep both versions</h3><p>If two drafts disagree, compare them side by side and choose what to keep.</p></article>
        </div>
      </section>
      <div className="public-next"><a href="/features">Explore features <ArrowRight/></a><a href="/platforms">Compare devices <ArrowRight/></a></div>
    </main>
    <SiteFooter />
  </div>;
}
