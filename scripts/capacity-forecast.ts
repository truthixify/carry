// Offline planning worksheet only. It does not read credentials, open
// customer data or request any resources. All rates are USD assumptions.
export const asOf='2026-12-29';
export const prices={
  // https://fly.io/pricing/ and https://fly.io/docs/about/pricing/
  cpuHour:0.0385,ramGiBHour:0.021875,hotGiBHour:0.000683,coldGiBHour:0.000027,
  exampleEgressGB:0.02,
  // Sample configured limits, not a quote for opted-out or prerecorded use.
  // Replace with the actual approved binding before budgeting a deployment.
  listenMicros:100,speakMicros:30,
};
type Scenario={name:string;activeDays:number;cpuSeconds:number;awakeMinutes:number;memoryMiB:number;storageMiB:number;
  outboundMB:number;speechMinutes:number;spokenCharacters:number;searchRequests:number;pushes:number;attempts:number};
export const scenarios:Scenario[]=[
  {name:'Light use',activeDays:2,cpuSeconds:40,awakeMinutes:8,memoryMiB:128,storageMiB:8,outboundMB:5,
    speechMinutes:0,spokenCharacters:0,searchRequests:0,pushes:2,attempts:1},
  {name:'Course week',activeDays:5,cpuSeconds:300,awakeMinutes:50,memoryMiB:256,storageMiB:60,outboundMB:95,
    speechMinutes:10,spokenCharacters:600,searchRequests:18,pushes:16,attempts:8},
  {name:'Large import',activeDays:1,cpuSeconds:210,awakeMinutes:15,memoryMiB:512,storageMiB:240,outboundMB:300,
    speechMinutes:0,spokenCharacters:0,searchRequests:4,pushes:1,attempts:2},
  {name:'Long recording',activeDays:1,cpuSeconds:180,awakeMinutes:22,memoryMiB:256,storageMiB:55,outboundMB:90,
    speechMinutes:50,spokenCharacters:2400,searchRequests:0,pushes:2,attempts:5},
  {name:'Interrupted batch',activeDays:3,cpuSeconds:500,awakeMinutes:78,memoryMiB:256,storageMiB:140,outboundMB:260,
    speechMinutes:4,spokenCharacters:0,searchRequests:14,pushes:5,attempts:12},
];
const week=7*24;
export function forecast(s:Scenario,owners:number){
  if(!Number.isSafeInteger(owners)||owners<1||owners>100_000)throw Error('Invalid owner count.');
  if(Object.entries(s).some(([name,value])=>name!=='name'&&(!Number.isSafeInteger(value)||Number(value)<0))||
     s.activeDays<1||s.activeDays>7||s.awakeMinutes>s.activeDays*24*60)throw Error('Invalid weekly workload.');
  const awake=s.awakeMinutes/60;
  const cpu=s.cpuSeconds/3600*prices.cpuHour;
  const ram=awake*s.memoryMiB/1024*prices.ramGiBHour;
  const hot=awake*s.storageMiB/1024*prices.hotGiBHour;
  const cold=week*s.storageMiB/1024*prices.coldGiBHour;
  const outbound=s.outboundMB/1000*prices.exampleEgressGB;
  const speech=(s.speechMinutes*60*prices.listenMicros+s.spokenCharacters*prices.speakMicros)/1_000_000;
  const variable=cpu+ram+hot+cold+outbound+speech;
  // A single shared service for the whole week. Growth in service load,
  // backup media, requests and support are intentionally not priced here.
  const shared=600/3600*prices.cpuHour+2*0.25*prices.ramGiBHour+0.5*(2*prices.hotGiBHour+week*prices.coldGiBHour);
  const total=shared+owners*variable;
  return {name:s.name,owners,shared,variable,cpu,ram,hot,cold,outbound,speech,total,perOwner:total/owners,
    perActiveDay:total/(owners*s.activeDays),workerSlots:owners,attempts:owners*s.attempts,searchRequests:owners*s.searchRequests,
    pushes:owners*s.pushes};
}

export function worksheet(){
  const rows=['| Weekly assumption | Owners | Shared | Per owner, variable | Total | Per owner | Per active owner-day | Worker slots | Worker attempts | Search requests | Pushes |',
    '| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |'];
  for(const s of scenarios)for(const n of [1,10,100]){
    const r=forecast(s,n);
    rows.push('| '+[r.name,n,...[r.shared,r.variable,r.total,r.perOwner,r.perActiveDay].map(v=>'$'+v.toFixed(4)),r.workerSlots,r.attempts,r.searchRequests,r.pushes].join(' | ')+' |');
  }
  return rows.join('\n');
}

if(import.meta.main){
  console.log('USD scenario estimates, '+asOf+'. Excludes separately priced providers, backup and support. No spend is authorized.');
  console.log(worksheet());
}
