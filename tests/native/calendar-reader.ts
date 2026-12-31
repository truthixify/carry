// Check the purpose-built export produced by CalendarFileTests with an
// independent implementation of iCalendar recurrence and observances.
import {readFileSync} from 'node:fs';
import {basename} from 'node:path';
import {strict as assert} from 'node:assert';
import ICAL from 'ical.js';

const source=process.argv[2];
assert(source && /^carry-fixture-[a-f0-9-]{36}\.ics$/i.test(basename(source)));
const data=readFileSync(source,'utf8');
const calendar=new ICAL.Component(ICAL.parse(data));
for (const component of calendar.getAllSubcomponents('vtimezone')) {
  ICAL.TimezoneService.register(new ICAL.Timezone(component));
}
const events=calendar.getAllSubcomponents('vevent').map(c=>new ICAL.Event(c));
assert.equal(events.length,3);
const lesson=events.find(e=>e.summary==='Busy')!;
assert(lesson.isRecurring());
const schedule=lesson.iterator();
const occurrences:string[]=[];
for(let date=schedule.next();date&&occurrences.length<12;date=schedule.next()) occurrences.push(date.toJSDate().toISOString());
assert.deepEqual(occurrences,['2027-03-01T14:00:00.000Z','2027-03-15T13:00:00.000Z',
 '2027-03-22T13:00:00.000Z','2027-03-29T13:00:00.000Z']);
const night=events.find(e=>e.summary.startsWith('Night'))!;
assert.equal(night.startDate.zone.tzid,'Asia/Tokyo');
assert.equal(night.startDate.toJSDate().toISOString(),'2027-03-19T14:30:00.000Z');
assert.equal(night.endDate.toJSDate().toISOString(),'2027-03-19T16:00:00.000Z');
assert.equal(night.summary,'Night, reeds; '+'🌿'.repeat(32));
const day=events.find(e=>e.summary==='Read syllabus')!;
assert(day.startDate.isDate&&day.endDate.isDate);
assert.equal(day.startDate.toString(),'2027-03-14');
assert.equal(day.endDate.toString(),'2027-03-15');
assert(!/Hydrology|Meeting|Private aim|ATTENDEE|DESCRIPTION|ATTACH|VALARM|mailto:/.test(data));
console.log('Independent iCalendar reader verified the skipped class, clock change, overnight event, all-day date and field boundaries.');
