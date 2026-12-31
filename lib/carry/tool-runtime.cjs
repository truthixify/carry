// Only these bundled libraries execute. All workspace text crosses the
// boundary as a JSON argument and can only reach typed cells or the parser.
(function (root) {
  'use strict';
  const m=typeof module==='object'?require('./tool-math.cjs'):root.CarryMath;
  const kinds=typeof module==='object'?require('./tool-kinds.cjs'):root.CarryKinds;
  const {owns,fail,day,numeric,cell,asNumber,decimal,print,math}=m;
  const maxSize=192000, maxSteps=75000;
  const id=/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
  function title(t,max=80) {
    if (typeof t!=='string'||!t.trim()||t.length>max) fail('Supply a label of up to '+max+' characters.');
  }
  function exact(v,keys) {
    if (!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))
      fail('This description contains an unsupported field or action.');
  }
  function list(values,limit,min=0) {
    if (!Array.isArray(values)||values.length<min||values.length>limit) fail('Use between '+min+' and '+limit+' entries in this list.');
    return values;
  }
  function key(name) {
    if (typeof name!=='string'||!/^[a-z][a-z0-9_]{0,31}$/.test(name)||['constructor','prototype','day'].includes(name))
      fail('Use a short field key in lowercase letters, digits and underscores.');
  }
  function positive(v) {
    if (!Number.isSafeInteger(v)||v<1||v>2147483647) fail('Check the record version.');
  }
  function at(field,row,fn) {
    try {return fn();} catch (err) {
      if (err?.code==='invalid'||err?.code==='limit') fail(err.message,err.field??field,err.row??row,err.code);
      throw err;
    }
  }
  function cycle(formulas) {
    const done=new Set(),path=new Set();
    function visit(k) {
      if (done.has(k)||!formulas.has(k)) return;
      if (path.has(k)) fail('Circular reference. Review the calculations for '+[...path,k].join(' → ')+'.',k);
      path.add(k);
      const {refs}=formulas.get(k);
      for (const dep of refs) visit(dep);
      path.delete(k);done.add(k);
    }
    for (const name of formulas.keys()) visit(name);
  }
  // Review fixed terms even when no saved row uses a prospective rule.
  // Guarded branches are lazy, just as they are in a real calculation.
  function fixedTerm(tree,spend) {
    spend();
    if(tree.constant)return tree.constant;
    if(tree.ref||['sum','count','group','linked'].includes(tree.op))return null;
    const unknown={};
    function unresolved(){throw unknown;}
    if(['if','fallback','all','any'].includes(tree.op)){
      try {return m.evaluate(tree,unresolved,unresolved,spend);}
      catch(error){if(error===unknown)return null;throw error;}
    }
    const values=tree.args.map(child=>fixedTerm(child,spend));
    if(tree.op==='divide'&&values[1]?.value===0n)fail('Cannot divide by zero. Correct the divisor.');
    if(values.some(value=>value==null))return null;
    return m.evaluate({op:tree.op,args:values.map(constant=>({constant}))},unresolved,unresolved,spend);
  }
  function calculate(book,review=false) {
    if (book?.format!==1) fail('This version needs a newer Carry. Keep the original file.',undefined,undefined,'unsupported');
    if (JSON.stringify(book).length>maxSize) fail('This tool is too large. Export it and divide the records into smaller groups.',undefined,undefined,'limit');
    exact(book,['title','format','kind','zone','fields','rows','policies','totals','actions','views']);
    title(book.title,120);title(book.zone,80);
    if (!/^(?:UTC|GMT|[A-Za-z_+-]+(?:\/[A-Za-z0-9_+-]+){1,3})$/.test(book.zone)) fail('Choose a named time zone.');
    if (!kinds.names.includes(book.kind)) fail('This type of tool needs a newer version of Carry.');
    let budget=maxSteps;
    const spend=()=>{if (--budget<0) fail('Calculation limit reached. Shorten the list or simplify a grouped formula.',undefined,undefined,'limit');};
    const fields=new Map(),rules=new Map(),records=new Map(),names=new Set(['day']),dependencies={};
    for (const f of list(book.fields,24,1)) {
      exact(f,['id','label','type','required','unit','unitFrom','computed','choices']);
      key(f.id);title(f.label);
      if (names.has(f.id)) fail('Each field needs its own key.',f.id);
      if (!['text','date','time','integer','decimal','money','choice','link','flag'].includes(f.type)||
        typeof f.required!=='boolean'||typeof f.computed!=='boolean') fail('Choose a supported field type.',f.id);
      if (f.unit && (!numeric.has(f.type)||!/^[A-Za-z][A-Za-z0-9_]{0,15}$/.test(f.unit)||f.unitFrom))
        fail('Use one unit or currency per value.',f.id);
      if (f.unitFrom && f.type!=='money') fail('Choose a currency field for a money value.',f.id);
      if (f.type==='choice') {
        list(f.choices,30,1).forEach(x=>title(x));
        if (new Set(f.choices).size!==f.choices.length) fail('Each choice should appear once.',f.id);
      } else if (f.choices?.length) fail('Use a choice field for a list of options.',f.id);
      names.add(f.id);fields.set(f.id,f);
    }
    for (const f of fields.values()) if (f.unitFrom) {
      const currency=fields.get(f.unitFrom);
      if (!currency||currency.computed||!['text','choice'].includes(currency.type)) fail('Choose a currency field in this table.',f.id);
    }
    for (const p of list(book.policies,32,1)) {
      exact(p,['version','from','formulas','cancels']);
      if (p.cancels!=null&&(!rules.has(p.cancels)||p.cancels<2||book.policies[p.cancels-1].cancels))
        fail('Check the policy being reversed.');
      if (p.version!==rules.size+1) fail('Rule versions must be consecutive.');
      day(p.from);
      if (p.version===1&&p.from!=='0001-01-01') fail('Keep the original rule available for older dates.');
      const formulas=new Map();
      exact(p.formulas,Array.from(fields.values()).filter(f=>f.computed).map(f=>f.id));
      for (const f of fields.values()) if (f.computed) {
        const expr=at(f.id,undefined,()=>m.parse(p.formulas[f.id],names));
        formulas.set(f.id,expr);
        if (p.version===kinds.policyFor(book,'9999-12-31')) dependencies[f.id]=expr.refs;
      }
      cycle(formulas);
      if(review&&p.version===kinds.policyFor(book,'9999-12-31')){
        for(const [key,formula] of formulas)at(key,undefined,()=>{
          const v=fixedTerm(formula.tree,spend),f=fields.get(key);
          if(!v||f.unitFrom||f.type==='link')return;
          const declared=cell(f,print(v),f.unit??'',new Set());
          if(declared)m.compatible(declared,v);
        });
      }
      rules.set(p.version,{from:p.from,formulas});
    }
    const ids=new Set();
    for (const row of list(book.rows,160)) {
      exact(row,['id','version','day','rule','cells','source']);
      if (!id.test(row.id)||ids.has(row.id)) fail('Each record needs a unique ID.');
      ids.add(row.id);records.set(row.id,row);positive(row.version);
      at('day',row.id,()=>day(row.day));
      if (!rules.has(row.rule)||rules.get(row.rule).from>row.day) fail('Select a rule in effect on this date.','day',row.id);
      exact(row.cells,Array.from(fields.values()).filter(f=>!f.computed).map(f=>f.id));
      if (row.source) {
        const s=row.source;
        exact(s,['block','revision','phrase','note']);
        if (!id.test(s.note)||!id.test(s.block)) fail('Check the original note and block.',undefined,row.id);
        positive(s.revision);title(s.phrase,1000);
      }
    }
    for (const action of list(book.actions,12)) {
      exact(action,['label','kind','field','value']);title(action.label);
      const f=fields.get(action.field);
      if (!['set','toggle','add','multiply','append','duplicate'].includes(action.kind)||!f||f.computed)
        fail('Choose an editable field and a local action.');
      if (action.kind==='toggle'&&f.type!=='flag') fail('Use a yes/no field for a toggle.',f.id);
      if (['add','multiply'].includes(action.kind)) {
        if (!numeric.has(f.type)) fail('Choose a number for this control.',f.id);
        decimal(action.value);
      } else if (['set','append'].includes(action.kind)) title(action.value,600);
    }
    for (const v of list(book.views,12)) {
      exact(v,['label','style','sort','descending','field','value']);title(v.label);
      if (!['list','table','schedule'].includes(v.style)||typeof v.descending!=='boolean'||
          !names.has(v.sort)||v.field&&!fields.has(v.field)) fail('Check the sort and filter fields of '+v.label+'.');
      if (v.field) title(v.value,600);
    }
    const cache=new Map(),path=new Set(),groups=new Map();
    function unit(f,row) {return f.unitFrom?row.cells[f.unitFrom]??'':f.unit??'';}
    function rollup(row,op,args) {
      const [k,by]=args;
      if (op==='linked') {
        if (fields.get(k)?.type!=='link') fail('Use a record link to look up a value.',k,row.id);
        const target=read(row,k);
        return target?read(records.get(target.value),by):null;
      }
      const label=by?print(read(row,by)):'';
      if (by&&!label) fail('A grouping field is missing.',by,row.id);
      const group=JSON.stringify([op,k,by,label]);
      if (groups.has(group)) return groups.get(group);
      let result=null,count=0;
      for (const other of records.values()) {
        spend();
        if (by&&print(read(other,by))!==label) continue;
        const value=read(other,k);
        if (op==='count') {if (value!=null) count++;continue;}
        if (value==null) fail('A value needed for the total is missing.',k,other.id);
        result=result==null?asNumber(value):math('plus',result,value);
      }
      if (op==='count') result=decimal(String(count));
      groups.set(group,result);
      return result;
    }
    function read(row,k) {
      spend();
      if (k==='day') return {type:'date',value:row.day};
      const code=row.id+'/'+k;
      if (cache.has(code)) return cache.get(code);
      if (path.has(code)||path.size>=48) fail('A record or calculation depends on itself. Check the links.',k,row.id);
      path.add(code);
      const f=fields.get(k);
      const value=at(k,row.id,()=>{
        if (!f.computed) return cell(f,row.cells[k],unit(f,row),ids);
        const expr=rules.get(row.rule).formulas.get(k);
        const output=m.evaluate(expr.tree,name=>read(row,name),(op,keys)=>rollup(row,op,keys),spend);
        const typed=cell(f,print(output),unit(f,row),ids);
        if (typed&&output) m.compatible(typed,output);
        return typed;
      });
      path.delete(code);cache.set(code,value);
      return value;
    }
    const rows=book.rows.map(row=>{
      const cells={};
      for (const k of fields.keys()) cells[k]=print(read(row,k));
      return {id:row.id,cells,notes:[]};
    });
    const totals=[];
    for (const t of list(book.totals,12)) {
      exact(t,['label','field','group']);title(t.label);
      if (!numeric.has(fields.get(t.field)?.type)||t.group&&!names.has(t.group)) fail('Check the numeric field and grouping for '+t.label+'.');
      const sums=new Map();
      for (const row of book.rows) {
        const n=read(row,t.field);
        if (!n) fail('An amount needed for a total is missing.',t.field,row.id);
        const label=t.group?print(read(row,t.group)):'';
        if (t.group&&!label) fail('Choose a group for this record.',t.group,row.id);
        const index=JSON.stringify([label,n.unit]);
        const old=sums.get(index);
        const value=old?at(t.field,row.id,()=>math('plus',old.value,n)):n;
        sums.set(index,{value,label});
      }
      for (const {label,value} of sums.values())
        totals.push({label:t.label,group:label,unit:value.unit,value:print(value)});
    }
    const report={rows,totals,dependencies,advice:[]};
    kinds.check(book,report,{read,spend});
    return report;
  }
  function same(a,b) {
    if (a===b) return true;
    if (!a||!b||typeof a!=='object'||typeof b!=='object'||Array.isArray(a)!==Array.isArray(b)) return false;
    const keys=Object.keys(a);
    return keys.length===Object.keys(b).length&&keys.every(k=>owns(b,k)&&same(a[k],b[k]));
  }
  function revise(book,policy,retroactive) {
    if (policy.version!==book.policies.length+1||policy.cancels!=null) fail('Reopen the current policy.');
    book.policies.push(policy);
    if (retroactive) for (const row of book.rows) if (row.day>=policy.from) {
      row.rule=policy.version;row.version++;
    }
    return book;
  }
  function reverse(book,event) {
    const {rows,...layout}=book;
    if (event.kind==='policy') {
      if (event.rule!==book.policies.length||event.rule<2)
        fail('A later rule depends on this one. Review the current formula before restoring it.');
      const prior=book.policies.at(-1);
      const previous=event.previous?.policies;
      if (!previous||prior.cancels) fail('Check the previous rule.');
      const original=previous[kinds.policyFor({policies:previous},prior.from)-1];
      book.policies.push({version:event.rule+1,from:prior.from,cancels:event.rule,formulas:original.formulas});
      for (const r of rows) if (r.rule===event.rule) {
        const old=event.rows.find(c=>c.id===r.id)?.before;
        r.rule=old&&old.day===r.day?old.rule:kinds.policyFor(book,r.day);
        r.version++;
      }
      return book;
    }
    if (event.kind==='schema') {
      if (!event.previous||book.policies.length!==event.rule) fail('Review the current schema before restoring it.');
      return {...event.previous,rows};
    }
    if (!['add','correct','remove'].includes(event.kind)) fail('Restore a single record, rule or schema change.');
    for (const change of event.rows) {
      if (same(change.before,change.after)) continue;
      const i=rows.findIndex(r=>r.id===change.id);
      if (!same(rows[i],change.after)) fail('This record changed later. Compare it before correcting it.',undefined,change.id);
      if (!change.before) rows.splice(i,1);
      else {
        const next={...change.before,version:(change.after??change.before).version+1};
        if (i<0) rows.push(next); else rows[i]=next;
      }
    }
    return {...layout,rows};
  }
  function run(input) {
    try {
      if (typeof input!=='string'||input.length>512000) fail('Use a smaller set of records.',undefined,undefined,'limit');
      const data=JSON.parse(input);
      if (data.op==='calculate'||data.op==='review')
        return JSON.stringify({ok:true,report:calculate(data.book,data.op==='review')});
      if (data.op==='references') {
        const book=data.book,fields=list(book.fields,24,1);
        const policy=list(book.policies,32,1).find(p=>p.version===data.index);
        if(!policy)fail('Choose the rule used by this record.');
        const names=new Set(['day',...fields.map(field=>field.id)]);
        const references=Object.fromEntries(fields.filter(f=>f.computed).map(f=>
          [f.id,at(f.id,undefined,()=>m.parse(policy.formulas[f.id],names)).refs]));
        return JSON.stringify({ok:true,references});
      }
      if (data.op==='blank') {
        const book=kinds.blank(data.kind,data.zone);
        calculate(book);
        return JSON.stringify({ok:true,book});
      }
      if (data.op==='revise'||data.op==='reverse') {
        const book=data.op==='revise'?revise(data.book,data.policy,data.retroactive):reverse(data.book,data.event);
        return JSON.stringify({ok:true,book,report:calculate(book,data.op==='revise')});
      }
      if (data.op==='control') {
        const book=kinds.control(data);
        return JSON.stringify({ok:true,book,report:calculate(book)});
      }
      fail('That operation is unavailable.');
    } catch (err) {
      const issue=err&&['invalid','limit','unsupported'].includes(err.code)?err:
        {code:'invalid',message:'Check the tool description, its fields and values.'};
      return JSON.stringify({ok:false,issue});
    }
  }
  if (typeof module==='object') module.exports=run;
  else root.CarryTools=run;
})(globalThis);
