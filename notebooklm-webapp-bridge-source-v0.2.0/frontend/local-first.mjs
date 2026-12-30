// Browser-only, no module side effects. Install once per app profile on a dedicated HTTPS origin.
const utf8 = new TextEncoder();
const decode = b => new TextDecoder('utf-8', {fatal:true}).decode(b);
const oneMiB = 1024*1024;
const check = (ok, code) => { if(!ok) throw Error(code); };
const asJSON = (value, accept, cap) => {
  const text = JSON.stringify(value, (_, item) => {
    check(!['undefined','function','symbol','bigint'].includes(typeof item)
          && (typeof item !== 'number'||Number.isFinite(item)), 'JSON');
    return item;
  });
  const encoded = utf8.encode(text);
  check(encoded.length <= cap, 'SIZE');
  check(accept(JSON.parse(text)) === true, 'SCHEMA');
  return encoded;
};
const sha = async b => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', b)), n=>n.toString(16).padStart(2,'0')).join('');
const day = () => new Date(Date.now()+9*3600000).toISOString().slice(0,10);
const b64 = array => {
  let s='';
  for(let i=0;i<array.length;i+=8192)s+=String.fromCharCode(...array.subarray(i,i+8192));
  return btoa(s);
};
const binary = raw => Uint8Array.from(atob(raw), ch=>ch.charCodeAt(0));

// Caller supplies only translations that actually exist. JP/CN are legacy Bible365 labels.
export function language(supported, override, preferences=navigator.languages, fallback='ko'){
  const normal = s => {
    try { const label=String(s).replaceAll('_','-').toLowerCase();
      return new Intl.Locale(label==='jp'?'ja':label==='cn'?'zh':label).baseName.toLowerCase();
    }catch{ return ''; }
  };
  const options=supported.map(normal);
  check(options.length>0 && !options.includes(''),'LANGUAGE_LIST');
  for(const pref of [override, ...(preferences||[]), fallback]){
    if(!pref || pref==='auto') continue;
    const name=normal(pref);
    if(!name)continue;
    for(let n=name;n;n=n.includes('-')?n.slice(0,n.lastIndexOf('-')):''){
      const i=options.indexOf(n);
      if(i>=0)return supported[i];
    }
    const maximal = new Intl.Locale(name).maximize();
    const j=options.findIndex(opt=>{
      const o=new Intl.Locale(opt).maximize();
      return o.language===maximal.language && o.script===maximal.script;
    });
    if(j!==-1)return supported[j];
  }
  return supported[0];
}
export function watchLanguage(supported, override, apply, fallback='ko'){
  let last;
  const refresh=()=>{
    const tag=language(supported,override(),navigator.languages?.length?navigator.languages:[navigator.language],fallback);
    if(tag!==last){apply(tag);last=tag;}
  };
  refresh();window.addEventListener('languagechange',refresh);
  return {refresh,stop:()=>window.removeEventListener('languagechange',refresh)};
}
function connect(name) {
  return new Promise((yes,no)=>{
    const r=indexedDB.open(name,1);
    r.onupgradeneeded=()=>r.result.createObjectStore('entries');
    r.onerror=()=>no(r.error);
    r.onsuccess=()=>{r.result.onversionchange=()=>r.result.close();yes(r.result);};
  });
}
function io(db,key,value){
  return new Promise((yes,no)=>{
    const tx=db.transaction('entries',value===undefined?'readonly':'readwrite');
    tx.onabort=()=>no(tx.error||Error('ABORTED'));
    const table=tx.objectStore('entries');
    const r=value===undefined?table.get(key):table.put(value,key);
    tx.oncomplete=()=>yes(r.result);
  });
}
async function download(path,cap){
  const url=new URL(path,location.origin);
  check(url.origin===location.origin,'ORIGIN');
  const controller=new AbortController();
  const timer=setTimeout(()=>controller.abort(),15000);
  try {
    const response=await fetch(url,{credentials:'omit',referrerPolicy:'no-referrer',redirect:'error',
      mode:'same-origin',cache:'no-store',signal:controller.signal});
    check(response.status===200 && /^application\/json\s*(;|$)/i.test(response.headers.get('content-type')||''),'HTTP_OR_MIME');
    check(Number(response.headers.get('content-length')||0)<=cap,'SIZE');
    const reader=response.body.getReader(),chunks=[];
    let length=0;
    for(;;){
      const {done,value}=await reader.read(); if(done)break;
      length+=value.length; check(length<=cap,'SIZE');chunks.push(value);
    }
    const bytes=new Uint8Array(length);
    let offset=0;
    for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.length;}
    return bytes;
  } finally {clearTimeout(timer);controller.abort();}
}

export async function openLocal({app,acceptPersonal,acceptPublic,maxPrivate=4*oneMiB,maxPublic=oneMiB}){
  check(isSecureContext && globalThis.indexedDB && crypto.subtle && navigator.locks,'UNSUPPORTED_BROWSER');
  check(typeof app==='string' && /^[a-z][a-z0-9-]{1,55}$/.test(app),'APP');
  check([maxPrivate,maxPublic].every(n=>Number.isSafeInteger(n)&&n>=1&&n<=64*oneMiB),'LIMIT');
  check(typeof acceptPersonal==='function' && typeof acceptPublic==='function','VALIDATORS');
  const base='taedi.local.v1:'+app;
  const lock=(area,fn)=>navigator.locks.request(base+':'+area,fn);
  const db=await connect(base);
  const read=k=>io(db,k);
  const write=(k,value)=>io(db,k,value);
  const key=await lock('private',async()=>{
    const existing=await read('key');
    if(existing)return existing;
    check(await read('private')===undefined,'KEY_MISSING');
    const created=await crypto.subtle.generateKey({name:'AES-GCM',length:256},false,['encrypt','decrypt']);
    await write('key',created);return await read('key');
  });
  check(key?.algorithm?.name==='AES-GCM' && !key.extractable && key.type==='secret','KEY');
  const cipher=(iv,revision)=>({name:'AES-GCM',iv,additionalData:utf8.encode(JSON.stringify([location.origin,base,revision]))});
  async function unseal(record){
    check(record?.schema==='taedi-private/1' && record.app===app && Number.isSafeInteger(record.revision)
           && record.revision>0 && typeof record.iv==='string' && record.iv.length===16
           && typeof record.data==='string' && record.data.length<=Math.ceil((maxPrivate+16)/3)*4,'ENVELOPE');
    const bytes=await crypto.subtle.decrypt(cipher(binary(record.iv),record.revision),key,binary(record.data));
    check(bytes.byteLength<=maxPrivate,'SIZE');
    const value=JSON.parse(decode(bytes));
    check(acceptPersonal(structuredClone(value))===true,'SCHEMA');
    return {revision:record.revision,value};
  }
  async function personal(){
    const record=await read('private');
    return record===undefined?{revision:0,value:null}:unseal(record);
  }
  function save(value,expectedRevision){
    const bytes=asJSON(value,acceptPersonal,maxPrivate);
    return lock('private',async()=>{
      const current=await personal();
      check(current.revision===expectedRevision,'STALE_WRITE');
      if(current.revision && JSON.stringify(current.value)===decode(bytes))return current.revision;
      const revision=current.revision+1;
      check(Number.isSafeInteger(revision),'REVISION');
      const iv=crypto.getRandomValues(new Uint8Array(12));
      const data=await crypto.subtle.encrypt(cipher(iv,revision),key,bytes);
      await write('private',{schema:'taedi-private/1',app,revision,iv:b64(iv),data:b64(new Uint8Array(data))});
      check((await personal()).revision===revision,'VERIFY');
      return revision;
    });
  }
  async function sealedJSON(){
    const record=await read('private');check(record!==undefined,'EMPTY');await unseal(record);
    return JSON.stringify(record);
  }
  async function inspectFile(text){
    check(typeof text==='string'&&text.length<=Math.ceil((maxPrivate+16)/3)*4+512,'SIZE');
    return unseal(JSON.parse(text));
  }
  async function valid(entry){
    if(!entry?.bytes || entry.bytes.length>maxPublic || !Number.isSafeInteger(entry.seq) || entry.seq<1)return null;
    if(await sha(entry.bytes)!==entry.hash)return null;
    try{
      const value=JSON.parse(decode(entry.bytes));
      if(acceptPublic(structuredClone(value))===true)return {seq:entry.seq,value};
    }catch{}
    return null;
  }
  async function catalog(){
    const state=await read('public');
    return await valid(state?.current) || await valid(state?.previous);
  }
  async function sync(){
    return lock('public',async()=>{
      const state=await read('public')||{};
      const current=await valid(state.current);
      const today=day();
      if(current && state.day===today)return {status:'already-checked',seq:current.seq};
      if(!navigator.onLine)return {status:'offline'};
      if(state.retryAt>Date.now()&&state.retryAt<=Date.now()+300000)return {status:'backoff'};
      const dir='/releases/'+app+'/';
      try{
        const m=JSON.parse(decode(await download(dir+'manifest.json',4096)));
        check(m?.schema==='taedi-public/1' && m.app===app && Number.isSafeInteger(m.seq) && m.seq>0
          && Number.isSafeInteger(m.size) && m.size>0 && m.size<=maxPublic
          && typeof m.hash==='string' && /^[a-f0-9]{64}$/.test(m.hash),'MANIFEST');
        check(m.seq>=(state.current?.seq||0),'DOWNGRADE');
        check(m.seq!==state.current?.seq||m.hash===state.current.hash,'SEQ_CONFLICT');
        const same=current && state.current.hash===m.hash;
        const bytes=same?state.current.bytes:await download(dir+m.hash+'.json',m.size);
        check(bytes.length===m.size,'SIZE');
        const next={seq:m.seq,hash:m.hash,bytes};
        check(await valid(next),'INTEGRITY_OR_SCHEMA');
        const previous=(!same && current)?state.current:state.previous;
        await write('public',{day:today,current:next,previous});
        return {status:same?'unchanged':'updated',seq:m.seq};
      }catch(e){
        await write('public',{...state,retryAt:Date.now()+300000}).catch(()=>{});
        throw e;
      }
    });
  }
  async function checkShell(directory='/'){
    return lock('shell',async()=>{
      if(!navigator.onLine)return {status:'offline'};
      const reg=await installStaticShell(directory);
      const today=day();
      const prior=await read('shell');
      if(prior?.day===today && reg.scope===prior.scope)return {status:'already-checked'};
      if(reg.active && !reg.installing && !reg.waiting)await reg.update();
      const w=reg.installing;
      if(w && !['installed','activating','activated','redundant'].includes(w.state)){
        await new Promise((ok,no)=>{
          const cleanup=()=>{clearTimeout(timer);w.removeEventListener('statechange',changed);};
          const timer=setTimeout(()=>{cleanup();no(Error('SHELL_TIMEOUT'));},60000);
          function changed(){
            if(['installed','activating','activated','redundant'].includes(w.state)){
              cleanup();if(w.state==='redundant')no(Error('SHELL_FAILED'));else ok();
            }
          }
          w.addEventListener('statechange',changed);changed();
        });
      }
      check((w?.state!=='redundant') && (reg.waiting||reg.active),'SHELL_NOT_READY');
      await write('shell',{day:today,scope:reg.scope});
      return {status:reg.waiting?'waiting':'ready'};
    });
  }
  function start(notify=()=>{},onError=()=>{},{shellDirectory=null,publicData=true}={}){
    let stopped=false, running=false;
    async function checkNow(){
      if(stopped||running||document.visibilityState==='hidden')return;
      running=true;
      try{
        if(shellDirectory!==null){
          try{const result=await checkShell(shellDirectory);if(!stopped)await notify({...result,kind:'shell'});}
          catch(e){if(!stopped)onError(e);}
        }
        if(publicData && !stopped){
          const result=await sync();if(!stopped)await notify({...result,kind:'catalog'});
        }
      }
      catch(e){if(!stopped)onError(e);}finally{running=false;}
    }
    const timer=setInterval(checkNow,15*60000);
    for(const name of ['online','pageshow','visibilitychange'])window.addEventListener(name,checkNow);
    checkNow();
    return ()=>{stopped=true;clearInterval(timer);for(const name of ['online','pageshow','visibilitychange'])window.removeEventListener(name,checkNow);};
  }
  return Object.freeze({personal,save,sealedJSON,inspectFile,catalog,sync,checkShell,start,close:()=>db.close()});
}

// Opt-in for a verified, entirely public static shell. Unknown / overlapping workers are left alone.
export async function installStaticShell(directory='/'){
  check(isSecureContext && navigator.serviceWorker,'NO_SW');
  const scope=new URL(directory,location.origin);
  check(scope.origin===location.origin && /^\/(?:[A-Za-z0-9_-]+\/)*$/.test(scope.pathname) &&
        !scope.search && !scope.hash && !scope.username && !scope.password &&
        location.href.startsWith(scope.href),'BAD_SCOPE');
  const api=navigator.serviceWorker;
  const script=new URL('taedi-public-sw.js',scope).href;
  for(const r of await api.getRegistrations()){
    if(!(scope.href.startsWith(r.scope)||r.scope.startsWith(scope.href)))continue;
    const workers=[r.active,r.waiting,r.installing].filter(Boolean);
    check(r.scope===scope.href && workers.length>0 && workers.every(w=>w.scriptURL===script),'SW_CONFLICT');
    return r;
  }
  return api.register(script,{scope:scope.href,updateViaCache:'none'});
}
