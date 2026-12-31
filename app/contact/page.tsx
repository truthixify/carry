import { Guide } from '../components/public';
import { siteMetadata } from '../public-meta';
import { Contact } from './contact';

export function generateMetadata() {
  return siteMetadata('/contact','Contact · Carry','Ask the service operator for help, even when you can’t sign in.');
}
export default function ContactPage() {
  return <Guide title="How can we help?" topic="Contact" intro="Describe what happened and what you expected. You can check for a reply here without signing in.">
    <Contact/>
    <h2>Looking for a quick answer?</h2>
    <p>Read the <a href="/help">user guide</a>, check <a href="/get">installation requirements</a> or <a href="/delete-account">start a deletion request</a>.</p>
  </Guide>;
}
