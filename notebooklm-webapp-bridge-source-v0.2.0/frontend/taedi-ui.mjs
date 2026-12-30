import './taedi-install.js';
// One isolated preference per origin. Does not read the host app's sessions or form fields.
import {openLocal, language} from './local-first.mjs';
const app="notebooklm-webapp-bridge", options=["ko", "en"], fallback="ko";
const listeners=new Set();
let explicit='auto', touched=false, revision=0, local=null, chain=Promise.resolve();
const allowed=value=>value==='auto'||options.includes(value);
const match=()=>language(options,explicit,globalThis.navigator?.languages?.length?navigator.languages:[globalThis.navigator?.language],fallback);
let resolved=match();
export const current=()=>resolved;
export const listen=callback=>{listeners.add(callback);return ()=>{listeners.delete(callback)}};
function publish(){
  const next=match();if(next===resolved)return;
  resolved=next;for(const fn of listeners)fn();
}
function note(code){document.documentElement.dataset.taediSettings=code;}
function persist(){
  if(!local)return;
  const value={mode:explicit,language:resolved};
  chain=chain.then(async()=>{
    try {revision=await local.save(value,revision); note('local');}
    catch(e){
      if(e.message==='STALE_WRITE'){
        const latest=await local.personal();
        revision=latest.revision;
        if(latest.value)explicit=latest.value.mode;
        publish(); note('changed-in-another-tab');return;
      }
      note('session-only');
    }
  }).catch(()=>note('session-only'));
}
export function choose(value){
  if(!allowed(value))return;
  touched=true;explicit=value;publish();persist();
}
function validObject(v,keys){return v && typeof v==='object' && !Array.isArray(v) && Object.keys(v).sort().join(',')===keys;}
async function start(){
  window.addEventListener('languagechange',()=>{if(explicit==='auto'){publish();persist();}});
  const db=await openLocal({app,maxPrivate:256,maxPublic:512,
    acceptPersonal:v=>!!validObject(v,'language,mode')&&allowed(v.mode)&&options.includes(v.language),
    acceptPublic:v=>!!validObject(v,'app,release,schema')&&v.schema===1&&v.app===app&&typeof v.release==='string'&&/^[a-zA-Z0-9_.-]{1,64}$/.test(v.release)
  });
  const saved=await db.personal();
  revision=saved.revision;
  if(!touched&&saved.value)explicit=saved.value.mode;
  local=db;publish();persist();
  try{deviceSettings(db)}catch{}
  const show=async()=>{
    const good=await db.catalog();
    if(good)document.documentElement.dataset.taediRelease=good.value.release;
  };
  await show();
  db.start(show,()=>{document.documentElement.dataset.taediUpdate='deferred';},{publicData:true,shellDirectory:null});
}
if(typeof window!=='undefined')start().catch(()=>note('session-only'));

// Explicit, same-browser language backup only. No reads of forms, sessions, projects or app storage.
function deviceSettings(db){
 if(document.getElementById('taedi-device-settings')||window.self!==window.top)return;
 const host=document.createElement('div');host.id='taedi-device-settings';
 const root=host.attachShadow({mode:'open'});
 root.innerHTML='<style>:host{display:block;grid-column:1/-1;clear:both;max-width:100%;color-scheme:light}details{font:14px/1.5 system-ui;color:#183341;background:#f1f5f9;padding:8px 14px;text-align:start;overflow-wrap:anywhere}summary,button{cursor:pointer}button{font:inherit;border:1px solid #456174;border-radius:8px;color:#183341;background:white;min-height:40px;margin:2px;padding:5px 12px}</style><details><summary></summary><p></p><button type="button"></button><button type="button"></button><input type="file" accept=".json,application/json" hidden><output role="status"></output><button type="button" hidden></button><button type="button" hidden></button></details>';
 const get=s=>root.querySelector(s),[save,load,apply,cancel]=root.querySelectorAll('button');
 const file=get('input'),out=get('output'),panel=get('details');
 const label=(ko,en)=>current()==='ko'?ko:en;
 const translate=()=>{
  host.lang=current()==='ko'?'ko':'en';
  get('summary').textContent=label('언어 설정 백업','Language backup');
  get('p').textContent=label('언어 설정만 저장합니다. 같은 사이트와 브라우저 프로필에서만 복원됩니다. 사이트 데이터를 지우면 열 수 없습니다.','Language only. Restore in this browser profile on this site. Clearing site data removes the key.');
  save.textContent=label('기기 전용 저장','Save device file');
  load.textContent=label('파일 확인','Review file');
  apply.textContent=label('언어 복원','Restore language');cancel.textContent=label('취소','Cancel');
 };
 let pending=null,run=0;
 const reset=()=>{run++;pending=null;out.textContent='';apply.hidden=cancel.hidden=true;};
 cancel.onclick=reset;panel.ontoggle=()=>{if(!panel.open)reset()};
 const fail=()=>{reset();out.textContent=label('파일과 브라우저를 확인하세요.','Check the file and browser profile.')};
 save.onclick=async()=>{
  reset();try{
   await chain;const raw=await db.sealedJSON(),v=await db.inspectFile(raw);
   if(v.revision!==revision||v.value.mode!==explicit)throw Error();
   const link=document.createElement('a');link.href=URL.createObjectURL(new Blob([raw],{type:'application/json'}));
   link.download=app+'-language-'+Date.now()+'.device.json';link.click();
   setTimeout(()=>URL.revokeObjectURL(link.href),30000);
  }catch{fail()}
 };
 load.onclick=()=>{reset();file.click()};
 file.onchange=async()=>{
  const f=file.files?.[0];file.value='';reset();const seq=run;if(!f)return;
  try{
   if(f.size>1024)throw Error();await chain;
   const v=await db.inspectFile(await f.text());if(seq!==run)return;
   pending={revision,mode:v.value.mode};out.textContent=label('선택한 언어 ','Language ')+pending.mode+' ';
   apply.hidden=cancel.hidden=false;
  }catch{if(seq===run)fail()}
 };
 apply.onclick=async()=>{
  const item=pending;reset();if(!item)return;
  await chain;
  if(item.revision!==revision)return fail();
  choose(item.mode);await chain;
  out.textContent=document.documentElement.dataset.taediSettings==='local'&&explicit===item.mode
    ?label('복원했습니다.','Restored.'):label('설정을 다시 확인하세요.','Check current settings.');
 };
 translate();listen(translate);document.body.append(host);
}
