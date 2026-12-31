import { SiteFooter, SiteHeader } from './components/public';
export default function NotFound() {
  return <div className="site"><SiteHeader /><main className="reading" id="main"><h1>This page is unavailable.</h1>
    <p>Check the address, <a href="/help">find help</a> or return to your workspace.</p><a className="btn primary" href="/app">Open workspace</a>
  </main><SiteFooter /></div>;
}
