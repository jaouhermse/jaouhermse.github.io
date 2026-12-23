/* Hält „Mein Bereich“ und „Kunden“ für offline bereit. Mit Netz wird immer zuerst die neueste Version geladen. Kundendaten landen hier nicht. */
const C='mb-seiten-1',LIB='mb-lib-1';
const CORE=['./','mb.js','manifest.json','icon-192.png','icon-180.png','kunden/','kunden/manifest.json','kunden/icon-192.png','kunden/icon-180.png','jm/icon-192.png','leben/icon-192.png'];
self.addEventListener('install',e=>e.waitUntil((async()=>{const c=await caches.open(C);await Promise.all(CORE.map(async u=>{const r=await fetch(u,{cache:'no-cache'});if(!r.ok)throw new Error(u);await c.put(new URL(u,location).href,r)}));await self.skipWaiting()})()));
self.addEventListener('activate',e=>e.waitUntil((async()=>{for(const k of await caches.keys())if(k!==C&&k!==LIB)await caches.delete(k);await self.clients.claim()})()));
const key=u=>u.origin+u.pathname.replace(/index\.html$/,'');
self.addEventListener('fetch',e=>{
 const q=e.request,u=new URL(q.url);if(q.method!=='GET')return;
 if(u.origin===location.origin){
  if(!u.pathname.startsWith(new URL('./',location).pathname)||/\.(zip|ps1|cmd)$/.test(u.pathname))return;
  e.respondWith((async()=>{
   const c=await caches.open(C),hit=()=>c.match(key(u));
   const net=fetch(u.href,{cache:'no-cache',credentials:'same-origin'}).then(async r=>{if(r.redirected)return Response.redirect(r.url,302);if(r.ok)await c.put(key(u),r.clone());return r});
   net.catch(()=>{});
   try{
    /* bei schlechtem Empfang nach 4 Sekunden die gespeicherte Seite nehmen */
    const r=await Promise.race([net,new Promise(ok=>setTimeout(ok,4000))]);
    if(r&&(r.ok||r.status<500))return r;return(await hit())||(await net);
   }catch(x){return(await hit())||Response.error()}
  })());return;
 }
 /* Texterkennung und Barcode-Modul (feste Versionen): einmal laden, danach offline */
 if(u.hostname==='cdn.jsdelivr.net')e.respondWith((async()=>{const c=await caches.open(LIB),h=await c.match(q.url);if(h)return h;const r=await fetch(q);if(r.ok&&r.type!=='opaque')await c.put(q.url,r.clone());return r})());
});
