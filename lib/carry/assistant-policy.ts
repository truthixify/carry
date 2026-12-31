// Contain a regression without taking down typed questions, notes or search.
// Evaluate on each request so an operator can stop generation independently.
export function assistanceAllowed(feature:'lessons'|'office',raw=process.env.CARRY_PAUSE_ASSISTANCE) {
  const stopped=(raw??'').toLowerCase().split(/[\s,]+/u);
  return !stopped.includes('all')&&!stopped.includes(feature);
}
