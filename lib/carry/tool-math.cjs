// This file is shipped byte-for-byte to the Apple app and the service.
// The only input language is the small expression grammar below.
(function (root) {
  'use strict';
  const scale = 10000n, maximum = 9999999999999999n;
  const numeric = new Set(['integer','decimal','money']);
  const owns = (v,key) => Object.prototype.hasOwnProperty.call(v,key);
  function fail(message, field, row, code='invalid') {
    throw {code, message, field, row};
  }
  function amount(value, unit='') {
    if (value > maximum || value < -maximum) fail('Keep the result within twelve whole digits.');
    return {type:'number', value, unit};
  }
  function decimal(raw,unit='') {
    if (typeof raw !== 'string' || !/^-?\d{1,12}(?:\.\d{1,4})?$/.test(raw))
      fail('Enter a number with up to twelve whole digits and four decimal places.');
    const parts=raw.replace(/^-/,'').split('.');
    const value=BigInt(parts[0])*scale+BigInt((parts[1]??'').padEnd(4,'0'));
    return amount(raw.startsWith('-') ? -value : value,unit);
  }
  function round(n,d) {
    if (d===0n) fail('Cannot divide by zero. Correct the divisor.');
    const a=n<0n?-n:n, b=d<0n?-d:d;
    const unsigned=a/b + (2n*(a%b)>=b?1n:0n);
    return (n<0n)!==(d<0n)?-unsigned:unsigned;
  }
  function print(v) {
    if (v==null) return '';
    if (v.type!=='number') return v.value;
    const n=v.value<0n?-v.value:v.value;
    const tail=String(n%scale).padStart(4,'0').replace(/0+$/,'');
    return (v.value<0n?'-':'')+String(n/scale)+(tail?'.'+tail:'');
  }
  function day(raw) {
    if (!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(raw) || raw.slice(0,4)==='0000')
      fail('Use a real date in YYYY-MM-DD format.');
    const stamp=Date.parse(raw+'T00:00:00Z');
    if (!Number.isFinite(stamp)||new Date(stamp).toISOString().slice(0,10)!==raw)
      fail('Check the month, day and leap year.');
    return stamp/86400000;
  }
  function cell(field,raw,unit,ids) {
    if (raw==null || raw==='') {
      if (field.required) fail('A value is required. Leave it optional only if the result can be unknown.');
      return null;
    }
    if (typeof raw!=='string'||raw.length>600||!raw.trim()) fail('Enter a value of up to 600 characters.');
    if (numeric.has(field.type)) {
      const n=decimal(raw,unit);
      if (field.type==='integer'&&n.value%scale!==0n) fail('Enter a whole number.');
      if (field.type==='money'&&!/^[A-Z]{3}$/.test(unit)) fail('Choose a three-letter currency code.');
      return n;
    }
    if (field.type==='date') day(raw);
    if (field.type==='time'&&!/^(?:[01]\d|2[0-3]):[0-5]\d$/.test(raw)) fail('Use a time from 00:00 to 23:59.');
    if (field.type==='flag'&&!['yes','no'].includes(raw)) fail('Choose yes or no.');
    if (field.type==='choice'&&!field.choices.includes(raw)) fail('Choose a listed value.');
    if (field.type==='link'&&!ids.has(raw)) fail('Choose a record in this tool.');
    return {type:['choice','link'].includes(field.type)?'text':field.type,value:raw};
  }
  function asNumber(v) {
    if (!v||v.type!=='number') fail('Supply a number first. A missing value differs from zero.');
    return v;
  }
  function compatible(a,b) {
    if (!a||!b) fail('A value is missing. Use present or fallback to handle an empty field.');
    if (a.type!==b.type || a.unit!==b.unit) fail('Use matching types, units and currencies.');
  }
  function math(op,a,b) {
    asNumber(a);asNumber(b);
    if (op==='times') {
      if (a.unit&&b.unit) fail('Multiply by a count or rate without a unit.');
      return amount(round(a.value*b.value,scale),a.unit||b.unit);
    }
    if (op==='divide') {
      if (b.unit&&b.unit!==a.unit) fail('The divisor has a different unit or currency.');
      return amount(round(a.value*scale,b.value),b.unit?'':a.unit);
    }
    compatible(a,b);
    if (op==='plus') return amount(a.value+b.value,a.unit);
    if (op==='minus') return amount(a.value-b.value,a.unit);
    if (op==='min') return a.value<b.value?a:b;
    if (op==='max') return a.value>b.value?a:b;
    fail('Use a supported calculation.');
  }
  const arities={plus:2,minus:2,times:2,divide:2,min:2,max:2,round:2,unit:2,
    eq:2,above:2,below:2,all:2,any:2,not:1,days:2,shift:2,if:3,present:1,fallback:2,
    sum:1,group:2,linked:2,count:1};
  function parse(source,fieldNames) {
    if (typeof source!=='string'||!source.trim()||source.length>320) fail('Enter a formula of at most 320 characters.');
    let pos=0,tokens=0;
    const refs=new Set();
    function skip() {while (pos<source.length&&/\s/.test(source[pos])) pos++;}
    function take(token) {skip();if (source[pos]!==token) return false;pos++;return true;}
    function term(depth) {
      if (++tokens>80||depth>12) fail('Split this formula into smaller calculations.');
      skip();
      const m=/^(?:[a-z][a-z0-9_]{0,31}|-?\d{1,12}(?:\.\d{1,4})?|"[^"\n\\]{0,80}")/.exec(source.slice(pos));
      if (!m) fail('Check the formula near character '+(pos+1)+'.');
      const word=m[0];pos+=word.length;
      if (word[0]==='"') return {constant:{type:'text',value:word.slice(1,-1)}};
      if (/^[-\d]/.test(word)) return {constant:decimal(word)};
      if (!take('(')) {
        if (!fieldNames.has(word)) fail('Unknown field “'+word+'”. Use a field key from this tool.');
        refs.add(word);return {ref:word};
      }
      if (!owns(arities,word)) fail('Unknown calculation “'+word+'”. Only the listed operations are allowed.');
      const args=[];
      do {args.push(term(depth+1));} while (take(','));
      if (!take(')') || args.length!==arities[word]) fail('Check the inputs for '+word+'.');
      if (['sum','group','count','linked'].includes(word)&&args.some(a=>!a.ref))
        fail('Provide field names to '+word+'.');
      return {op:word,args};
    }
    const tree=term(1);
    skip();if (pos!==source.length) fail('Unexpected text after the formula.');
    return {tree,refs:Array.from(refs)};
  }
  function flag(ok) {return {type:'flag',value:ok?'yes':'no'};}
  function yes(x) {
    if (!x||x.type!=='flag') fail('Use a yes/no field or a comparison.');
    return x.value==='yes';
  }
  function evaluate(tree,read,rollup,spend) {
    spend();
    if (tree.constant) return tree.constant;
    if (tree.ref) return read(tree.ref);
    const {op,args}=tree;
    const val=i=>evaluate(args[i],read,rollup,spend);
    if (['sum','group','count','linked'].includes(op)) return rollup(op,args.map(a=>a.ref));
    const a=val(0);
    if (op==='if') return yes(a)?val(1):val(2);
    if (op==='fallback') return a??val(1);
    if (op==='present') return flag(a!=null);
    if (op==='not') return flag(!yes(a));
    if (op==='all') return flag(yes(a)&&yes(val(1)));
    if (op==='any') return flag(yes(a)||yes(val(1)));
    const b=val(1);
    if (op==='days') {
      if (a?.type!=='date'||b?.type!=='date') fail('Choose two dates to measure calendar days.');
      return amount(BigInt(day(a.value)-day(b.value))*scale,'days');
    }
    if (op==='shift') {
      if (a?.type!=='date'||asNumber(b).value%scale||b.unit&&b.unit!=='days') fail('Move a date by a whole number of days.');
      const stamp=day(a.value)+Number(b.value/scale);
      if (stamp< -719162||stamp>2932896) fail('Choose a date between years 1 and 9999.');
      return {type:'date',value:new Date(stamp*86400000).toISOString().slice(0,10)};
    }
    if (op==='unit') {
      if (asNumber(a).unit||b?.type!=='text'||!/^[a-zA-Z][a-zA-Z0-9_]{0,15}$/.test(b.value))
        fail('Label a plain number with one unit. Do not convert units or currencies here.');
      return amount(a.value,b.value);
    }
    if (op==='round') {
      if (asNumber(b).unit||b.value<0n||b.value>4n*scale||b.value%scale) fail('Round to between zero and four decimal places.');
      const factor=10n**(4n-b.value/scale);
      return amount(round(asNumber(a).value,factor)*factor,a.unit);
    }
    if (op==='eq'||op==='above'||op==='below') {
      compatible(a,b);
      return flag(op==='eq'?a.value===b.value:op==='above'?a.value>b.value:a.value<b.value);
    }
    return math(op,a,b);
  }
  const api=Object.freeze({fail,owns,numeric,decimal,print,day,cell,asNumber,compatible,math,parse,evaluate,scale,amount});
  if (typeof module==='object') module.exports=api;
  else root.CarryMath=api;
})(globalThis);
