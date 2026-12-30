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
  const show=async()=>{
    const good=await db.catalog();
    if(good)document.documentElement.dataset.taediRelease=good.value.release;
  };
  await show();
  db.start(show,()=>{document.documentElement.dataset.taediUpdate='deferred';},{publicData:true,shellDirectory:null});
}
if(typeof window!=='undefined')start().catch(()=>note('session-only'));
