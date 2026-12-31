// Starting controls and the cross-record checks that accompany each list.
// No command here has a channel to another project or to an external service.
(function (root) {
  'use strict';
  const m=typeof module==='object'?require('./tool-math.cjs'):root.CarryMath;
  const {fail,decimal,print,math,scale}=m;
  const titles={coursework:'Assignments',training:'Training log',tutoring:'Lesson register',
    orders:'Orders and capacity',exams:'Exam practice',invoices:'Invoice drafts',production:'Shot list',
    expenses:'Expenses',packing:'Packing checklist',applications:'Application tracker',list:'My list'};
  const names=Object.keys(titles);
  function blank(kind,zone) {
    if (!names.includes(kind)) fail('Choose an available tool.');
    const fields=[],actions=[],totals=[],views=[],formulas={};
    function field(id,label,type='text',required=true,options={}) {
      fields.push({id,label,type,required,computed:false,...options});
    }
    function choice(id,label,values) {field(id,label,'choice',true,{choices:values});}
    function formula(id,label,expr,type='decimal',options={}) {
      field(id,label,type,true,{computed:true,...options});formulas[id]=expr;
    }
    function control(label,kind,field,value) {actions.push({label,kind,field,value});}
    function total(label,field,group) {totals.push({label,field,group});}
    function view(label,style,sort,field,value) {views.push({label,style,sort,descending:false,field,value});}
    function currency() {field('currency','Currency code');}
    const money={unitFrom:'currency'};
    switch(kind) {
      case 'coursework':
        field('name','Assignment');field('due','Due','date',false);
        field('requires','Prerequisite','link',false);field('done','Submitted','flag');
        formula('ready','Prerequisite met','if(present(requires),linked(requires,done),eq(1,1))','flag');
        control('Change submission','toggle','done');
        view('Outstanding','schedule','due','done','no');
        view('Blocked','list','due','ready','no');
        break;
      case 'training':
        field('name','Exercise');
        field('plan_sets','Planned sets','integer');field('plan_reps','Planned reps','integer');
        field('sets','Sets','integer');field('reps','Reps per set','integer');
        formula('target','Planned','times(plan_sets,plan_reps)','integer');
        formula('actual','Repetitions','times(sets,reps)','integer');
        formula('difference','Change','minus(actual,target)','integer');
        control('Another rep per set','add','reps','1');
        control('Next session','duplicate','name');
        total('Repetitions','actual','name');
        break;
      case 'tutoring':
        field('name','Student');
        choice('event','Entry',['Paid','Single','Paired','Adjustment']);
        field('quantity','Number','decimal');
        formula('credits','Credit change',creditFormula('1'),'decimal',{unit:'credits'});
        control('Lesson completed','append','event','Single');
        control('Paired lesson','append','event','Paired');
        total('Balance','credits','name');
        view('Paired lessons','schedule','day','event','Paired');
        break;
      case 'orders':
        field('name','Name');
        choice('event','Entry',['Capacity','Pickup','Request']);
        field('start','From','time');field('end','Until','time');field('slots','Slots','integer');
        control('Double request','multiply','slots','2');
        view('Pickups','schedule','day','event','Pickup');
        break;
      case 'exams':
        field('name','Subject');field('exam','Exam date','date');field('concept','Concept to practise');
        field('minutes','Review minutes','integer');field('available','Available minutes that day','integer');
        field('missed','Needs practice','flag');
        formula('remaining','Review time','if(missed,minutes,0)','integer');
        control('Change practice status','toggle','missed');
        total('Review minutes','remaining','day');view('Needs practice','schedule','day','missed','yes');
        break;
      case 'invoices':
        field('name','Client');field('work','Deliverable');field('units','Units','decimal');
        currency();field('rate','Price per unit','money',true,money);field('approved','Approved','flag');
        formula('amount','Draft amount','if(approved,times(units,rate),times(0,rate))','money',money);
        control('Change approval','toggle','approved');total('Invoice draft','amount','name');
        view('Approved work','table','name','approved','yes');
        break;
      case 'production':
        field('name','Draft or take');choice('event','Type',['Draft','Take']);
        field('shot','Shot reference');field('approved','Approved take','flag');field('time','Shoot time','time',false);
        control('Change take approval','toggle','approved');
        view('Drafts','schedule','day','event','Draft');
        break;
      case 'expenses':
        field('name','Item');field('category','Category');currency();
        field('amount','Amount','money',true,money);field('confirmed','Confirmed','flag');
        formula('cost','Included amount','if(confirmed,amount,times(0,amount))','money',money);
        control('Change confirmation','toggle','confirmed');total('Confirmed','cost','category');
        view('Needs a check','table','day','confirmed','no');
        break;
      case 'packing':
        field('name','Piece');field('events','Events, separated by commas');
        choice('state','Status',['Packed','Available','Removed','Required']);
        control('Pack','set','state','Packed');control('Remove from bag','set','state','Removed');
        view('In the bag','list','name','state','Packed');
        break;
      case 'applications':
        field('name','Organization');field('role','Role', 'text',false);
        field('status','Status');field('submitted','Submitted','date',false);
        control('Mark as submitted','set','status','Submitted');
        view('Submitted','list','submitted','status','Submitted');
        break;
      case 'list':
        field('name','Item');field('quantity','Count','integer');field('done','Done','flag');
        control('Add one','add','quantity','1');control('Change status','toggle','done');total('Count','quantity');
        break;
    }
    view('All records','list','day');view('By date','schedule','day');view('Table','table',fields[0].id);
    return {format:1,title:titles[kind],zone,kind,fields,policies:[{version:1,from:'0001-01-01',formulas}],rows:[],actions,views,totals};
  }
  function creditFormula(rate) {
    decimal(rate);
    return 'unit(if(eq(event,"Single"),times(-1,quantity),if(eq(event,"Paired"),times(-'+rate+',quantity),quantity)),"credits")';
  }
  function policyFor(book,day) {
    m.day(day);
    const cancelled=new Set();
    for (let i=book.policies.length-1;i>=0;i--) {
      const rule=book.policies[i];
      if (rule.cancels) cancelled.add(rule.cancels);
      else if (!cancelled.has(rule.version)&&rule.from<=day) return rule.version;
    }
    fail('No rule covers this date.');
  }
  function control(data) {
    const {book,row:source,action,index,day,id}=data;
    const a=book.actions[index??action],r=book.rows.find(item=>item.id===source);
    if (!a||!r) fail('Open the latest record before using this control.');
    if (book.kind==='orders'&&r.cells.event!=='Request') fail('Existing pickups and capacity stay fixed. Edit a request.');
    if (book.kind==='production'&&r.cells.event!=='Take') fail('Choose a take to change its approval.');
    if (book.kind==='packing'&&r.cells.state==='Required') fail('Keep the event requirement separate from its pieces.');
    if (a.kind==='append'||a.kind==='duplicate') {
      const cells={...r.cells};
      if (a.kind==='append') {
        cells[a.field]=a.value;
        if (book.kind==='tutoring') cells.quantity='1';
      }
      book.rows.push({id,day,version:1,rule:policyFor(book,day),cells});
    } else {
      const old=r.cells[a.field];
      if (a.kind==='toggle') r.cells[a.field]=old==='yes'?'no':'yes';
      else if (a.kind==='set') r.cells[a.field]=a.value;
      else if (a.kind==='multiply'||a.kind==='add')
        r.cells[a.field]=print(math(a.kind==='multiply'?'times':'plus',decimal(old),decimal(a.value)));
      else fail('Use a local record control.');
      r.version++;
    }
    return book;
  }
  function packing(book,report,spend) {
    const events=new Map(),options=[];
    let packed=0,needed=0;
    for (const [i,r] of book.rows.entries()) {
      let mask=0;
      for (const raw of r.cells.events.split(',')) {
        const event=raw.trim();
        if (!event) fail('Name each event.','events',r.id);
        if (!events.has(event)) events.set(event,1<<events.size);
        if (events.size>12) fail('Use up to twelve distinct events for an exact packing check.','events',r.id);
        mask|=events.get(event);
      }
      if (r.cells.state==='Packed') packed|=mask;
      if (r.cells.state!=='Available') needed|=mask;
      if (r.cells.state==='Available') options.push({i,mask});
    }
    if (!needed) return;
    const uncovered=needed&~packed;
    if (!uncovered) {report.advice.push('Every planned event is covered.');return;}
    // Dynamic programming gives minimum additional pieces, with a stable
    // tie-break by current order. A candidate may be used at most once.
    const best=new Map([[0,[]]]);
    for (const item of options) {
      for (const [mask,chosen] of Array.from(best.entries())) {
        spend();
        const next=mask|(item.mask&uncovered);
        if (!best.has(next)||best.get(next).length>chosen.length+1) best.set(next,[...chosen,item.i]);
      }
    }
    const possible=options.reduce((a,t)=>a|t.mask,0)&uncovered;
    const missing=Array.from(events.keys()).filter(k=>events.get(k)&uncovered&~possible);
    if (missing.length) report.advice.push('No available piece covers '+missing.join(', ')+'.');
    if (possible) {
      const selected=best.get(possible);
      report.advice.push('Minimum extra pieces for '+(missing.length?'the other events':'full coverage')+' · '+selected.length+' · '+
        selected.map(i=>book.rows[i].cells.name).join(', '));
      for (const i of selected) report.rows[i].notes.push('Suggested replacement');
    }
  }
  function capacity(book,report,spend) {
    function minutes(s) {return Number(s.slice(0,2))*60+Number(s.slice(3));}
    function time(n) {return String(Math.floor(n/60)).padStart(2,'0')+':'+String(n%60).padStart(2,'0');}
    const days=new Map();
    // Each change to the remaining capacity defines an interval. A moved
    // request must fit for its full duration, including any intervening pickup.
    for (const r of book.rows) {
      const c=r.cells;
      if (c.end<=c.start) fail('Choose an end time after the start on this day.','end',r.id);
      const edges=days.get(r.day)??new Map();
      const n=(c.event==='Capacity'?1n:-1n)*decimal(c.slots).value/scale;
      const start=minutes(c.start),end=minutes(c.end);
      edges.set(start,(edges.get(start)??0n)+n);
      edges.set(end,(edges.get(end)??0n)-n);
      days.set(r.day,edges);
    }
    const windows=[];
    for (const day of Array.from(days.keys()).sort()) {
      const edges=days.get(day),points=Array.from(edges.keys()).sort((a,b)=>a-b);
      let free=0n;
      for (let j=0;j<points.length-1;j++){
        free+=edges.get(points[j]);
        windows.push({day,start:points[j],end:points[j+1],free});
      }
    }
    for (const [i,r] of book.rows.entries()) {
      const c=r.cells;
      if (c.event!=='Request') continue;
      const start=minutes(c.start),end=minutes(c.end),need=decimal(c.slots).value/scale;
      let low=null,proposal=null,from=null,last=null;
      for (const w of windows) {
        spend();
        const overlaps=w.day===r.day&&w.start<end&&w.end>start;
        if (overlaps&&(low==null||w.free<low)) low=w.free;
        if (w.day<r.day||w.day===r.day&&w.end<=start||proposal) continue;
        if (last!==w.day) {from=null;last=w.day;}
        if (w.free+(overlaps?need:0n)<need) {from=null;continue;}
        if (from==null) from=w.start;
        if (w.end-from>=end-start) proposal={id:r.id,day:w.day,start:time(from),end:time(from+end-start)};
      }
      const note=low<0n?String(-low)+(low===-1n?' slot short':' slots short'):String(low)+(low===1n?' slot free':' slots free');
      const notes=report.rows[i].notes;
      notes.push(note);
      if (low<0n) {
        if (proposal) {
          (report.moves??=[]).push(proposal);
          notes.push('Possible time · '+proposal.day+' '+proposal.start+'–'+proposal.end);
        } else notes.push('No later window in the entered capacity covers this whole request.');
      }
      report.advice.push(c.name+' · '+notes.join(' · ')+' · '+r.day+' '+c.start+'–'+c.end+'. No pickup promised.');
    }
  }
  function studyMoves(book,report,reviews,spend) {
    const days=Array.from(reviews.keys()).sort();
    for (const day of days) {
      const t=reviews.get(day);
      report.advice.push(day+' · '+String(t.used/scale)+' of '+String(t.cap/scale)+' minutes'+
        (t.used>t.cap?' · Move '+String((t.used-t.cap)/scale)+' minutes to another day.':''));
      if (t.used<=t.cap) continue;
      const options=book.rows.map((r,i)=>({r,i})).filter(({r})=>r.day===day&&r.cells.missed==='yes')
        .sort((a,b)=>a.r.cells.exam<b.r.cells.exam?1:a.r.cells.exam>b.r.cells.exam?-1:0);
      let outstanding=t.used-t.cap;
      for (const {r,i} of options) {
        const length=decimal(r.cells.minutes).value;
        const target=days.find(candidate=>{
          spend();
          const slot=reviews.get(candidate);
          return candidate>day&&candidate<r.cells.exam&&slot.cap-slot.used-slot.reserved>=length;
        });
        if (!target) continue;
        const slot=reviews.get(target);
        slot.reserved+=length;
        (report.moves??=[]).push({id:r.id,day:target,available:print(m.amount(slot.cap))});
        report.rows[i].notes.push('Review on '+target+' instead · exam stays on '+r.cells.exam);
        outstanding-=length;
        if (outstanding<=0n) break;
      }
      if (outstanding>0n) report.advice.push('No later study slot fits before the exams. Still short by '+String(outstanding/scale)+' minutes.');
    }
  }
  function check(book,report,context) {
    const {spend,read}=context;
    const base=blank(book.kind,book.zone);
    for (const f of base.fields) {
      const field=book.fields.find(v=>v.id===f.id);
      if (!field||field.type!==f.type||field.computed!==f.computed||f.required&&!field.required||
          f.unitFrom!==field.unitFrom||f.unit!==field.unit||f.choices&&f.choices.join('|')!==field.choices.join('|'))
        fail('Keep the original type and required values for '+f.label+'.',f.id);
    }
    const byID=new Map(book.rows.map(r=>[r.id,r]));
    const reviews=new Map(),takes=new Map();
    for (const [i,r] of book.rows.entries()) {
      const c=report.rows[i].cells,notes=report.rows[i].notes;
      function positive(...fields) {
        for (const field of fields) if (read(r,field).value<=0n) fail('Enter a positive amount.',field,r.id);
      }
      switch (book.kind) {
        case 'coursework': {
          const seen=new Set([r.id]);
          let next=c.requires;
          while (next) {
            spend();
            if (seen.has(next)) fail('Break this prerequisite cycle.','requires',r.id);
            seen.add(next);
            const prior=byID.get(next);
            if (!prior) fail('Choose a prerequisite in this list.','requires',r.id);
            if (prior.cells.done!=='yes') notes.push('Blocked by '+prior.cells.name);
            next=prior.cells.requires;
          }
          if (!notes.length&&c.done==='no') notes.push('Ready to submit');
          break;
        }
        case 'training':
          positive('sets','reps','plan_sets','plan_reps');
          notes.push(c.actual+' repetitions · plan '+c.target+' · difference '+c.difference);
          break;
        case 'tutoring':
          if (c.event!=='Adjustment') positive('quantity');
          if (['Single','Paired'].includes(c.event)&&read(r,'quantity').value%scale) fail('Use a whole number of lessons.','quantity',r.id);
          if (['Single','Paired'].includes(c.event)&&read(r,'credits').value>0n) fail('Attendance cannot increase the balance.','credits',r.id);
          break;
        case 'orders':positive('slots');break;
        case 'exams':
          positive('minutes','available');
          if (r.day>c.exam) fail('Move the review to or before its fixed exam.','day',r.id);
          const entry=reviews.get(r.day)??{used:0n,cap:read(r,'available').value,reserved:0n};
          if (entry.cap!==read(r,'available').value) fail('Use the same time budget for this day.','available',r.id);
          reviews.set(r.day,entry);
          if (c.missed==='yes') {
            entry.used+=read(r,'minutes').value;
            notes.push('Explain '+c.concept+' from memory, then check your work. Exam '+c.exam+'.');
          }
          break;
        case 'invoices':
          positive('units','rate');
          if (c.approved==='no'&&read(r,'amount').value!==0n) fail('Unapproved work cannot enter an invoice draft.','amount',r.id);
          notes.push(c.approved==='yes'?'Approved for draft only':'Awaiting approval');
          break;
        case 'expenses':
          if (c.confirmed==='no'&&read(r,'cost').value!==0n) fail('Only confirmed amounts belong in totals.','cost',r.id);
          if (c.confirmed==='no') notes.push('Excluded until confirmed');
          break;
        case 'production':
          if (c.event==='Take'&&c.approved==='yes') {
            if (takes.has(c.shot)) fail('Choose one approved take for each shot.','approved',r.id);
            takes.set(c.shot,c.name);
          } else if (c.event==='Draft'&&c.approved==='yes') fail('Approve a take separately from the draft.','approved',r.id);
          break;
      }
    }
    if (book.kind==='production') for (const [i,r] of book.rows.entries()) {
      if (r.cells.event==='Draft') report.rows[i].notes.push(takes.has(r.cells.shot)?
        r.cells.shot+' · '+takes.get(r.cells.shot):'Missing shot · '+r.cells.shot);
    }
    if (book.kind==='invoices'&&book.rows.length) report.advice.push('Draft only. Nothing was sent or charged.');
    if (book.kind==='orders') capacity(book,report,spend);
    if (book.kind==='packing') packing(book,report,spend);
    if (book.kind==='exams') studyMoves(book,report,reviews,spend);
  }
  const api=Object.freeze({names,blank,control,check,creditFormula,policyFor});
  if (typeof module==='object') module.exports=api;
  else root.CarryKinds=api;
})(globalThis);
