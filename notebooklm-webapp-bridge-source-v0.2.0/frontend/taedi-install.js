// Only this app-owned worker may occupy the scope. Preserve all other registrations.
const registerAssets=async()=>{
  if(!isSecureContext || !navigator.serviceWorker || import.meta.env?.DEV || !navigator.onLine)return;
  const box=navigator.serviceWorker;
  const scope=location.origin+'/', script=scope+'taedi-public-sw.js';
  const regs=await box.getRegistrations();
  if(regs.some(r=>r.scope!==scope || [r.active,r.installing,r.waiting].some(w=>w && w.scriptURL!==script)))return;
  const active=regs.find(r=>r.scope===scope);
  if(!active){await box.register(script,{scope,updateViaCache:'none'});return;}
  const key='taedi:bundle:checked', today=new Date().toISOString().slice(0,10);
  if(!active.installing&&!active.waiting&&localStorage.getItem(key)!==today){
    await active.update();localStorage.setItem(key,today);
  }
};
function checkAssets(){
  if(document.visibilityState==='hidden')return;
  const task=navigator.locks?navigator.locks.request('taedi:assets',registerAssets):registerAssets();
  task.catch(()=>{document.documentElement.dataset.taediBundle='deferred';});
}
if(typeof window!=='undefined'){
  if(document.readyState==='complete')checkAssets();else window.addEventListener('load',checkAssets,{once:true});
  window.addEventListener('online',checkAssets);
  document.addEventListener('visibilitychange',checkAssets);
  setInterval(checkAssets,60*60*1000);
}
