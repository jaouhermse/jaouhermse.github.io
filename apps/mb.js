/* Mein Bereich – gemeinsame Sperre und Verschlüsselung (Startseite + Kunden).
   Ein zufälliger 256-Bit-Schlüssel verschlüsselt die Daten (AES-GCM). Er wird nie im Klartext dauerhaft gespeichert:
   - mb_vault: Schlüssel, verpackt mit der PIN (PBKDF2, 600.000 Durchläufe)
   - mb_bio:   Schlüssel, verpackt mit Face ID / Fingerabdruck (WebAuthn PRF)
   Während die App offen ist, liegt er im Arbeitsspeicher und in sessionStorage (nur für den Wechsel zwischen den Seiten). */
(()=>{
const KEEP=60e3,ITER=600000;
const L=localStorage,S=sessionStorage;
const te=new TextEncoder(),td=new TextDecoder();
const rnd=n=>crypto.getRandomValues(new Uint8Array(n));
const b64=b=>{const u=new Uint8Array(b);let s='';for(let i=0;i<u.length;i+=32768)s+=String.fromCharCode.apply(null,u.subarray(i,i+32768));return btoa(s)};
const unb64=s=>Uint8Array.from(atob(s.replace(/-/g,'+').replace(/_/g,'/')),c=>c.charCodeAt(0));
const json=k=>{try{return JSON.parse(L.getItem(k)||'null')}catch(e){return null}};
const APPLE=/iP(hone|ad|od)|Mac/.test(navigator.userAgent),BIO=APPLE?'Face ID':'Fingerabdruck';

let raw=null,key=null,waiters=[],graceUntil=0,busy=false;

/* ---------- Verschlüsselung ---------- */
const aes=r=>crypto.subtle.importKey('raw',r,'AES-GCM',false,['encrypt','decrypt']);
async function seal(k,bytes){const iv=rnd(12);return{iv,ct:await crypto.subtle.encrypt({name:'AES-GCM',iv},k,bytes)}}
const open=(k,o)=>crypto.subtle.decrypt({name:'AES-GCM',iv:o.iv},k,o.ct);
async function pinKey(pin,salt,iter){
 const m=await crypto.subtle.importKey('raw',te.encode(pin),'PBKDF2',false,['deriveKey']);
 return crypto.subtle.deriveKey({name:'PBKDF2',hash:'SHA-256',salt,iterations:iter},m,{name:'AES-GCM',length:256},false,['encrypt','decrypt']);
}
async function prfKey(secret){
 const m=await crypto.subtle.importKey('raw',secret,'HKDF',false,['deriveKey']);
 return crypto.subtle.deriveKey({name:'HKDF',hash:'SHA-256',salt:new Uint8Array(32),info:te.encode('mein-bereich')},m,{name:'AES-GCM',length:256},false,['encrypt','decrypt']);
}
async function saveVault(pin){
 const salt=rnd(16),o=await seal(await pinKey(pin,salt,ITER),raw);
 const v={v:1,salt:b64(salt),iter:ITER,iv:b64(o.iv),ct:b64(o.ct)};
 const back=new Uint8Array(await open(await pinKey(pin,salt,ITER),{iv:unb64(v.iv),ct:unb64(v.ct)}));
 if(b64(back)!==b64(raw))throw new Error('Prüfung fehlgeschlagen');
 L.setItem('mb_vault',JSON.stringify(v));L.setItem('mb_len',String(pin.length));
}
async function fromPin(pin){
 const v=json('mb_vault');
 if(v){try{return new Uint8Array(await open(await pinKey(pin,unb64(v.salt),v.iter),{iv:unb64(v.iv),ct:unb64(v.ct)}))}catch(e){return null}}
 /* bisherige PIN (einfacher Prüfwert): einmal prüfen, danach auf den Tresor umstellen */
 const h=[...new Uint8Array(await crypto.subtle.digest('SHA-256',te.encode('kd:'+pin)))].map(x=>x.toString(16).padStart(2,'0')).join('');
 if(h!==L.getItem('k_pin'))return null;
 raw=rnd(32);await saveVault(pin);L.removeItem('k_pin');L.removeItem('mb_cred');return raw;
}

/* ---------- Offen / gesperrt ---------- */
const alive=()=>Date.now()<(+S.getItem('mb_u')||0);
const keep=()=>{if(raw)S.setItem('mb_u',String(Math.max(Date.now()+KEEP,graceUntil)))};
async function accept(r){
 raw=r;key=await aes(r);S.setItem('mb_s',b64(r));keep();hide();
 const w=waiters;waiters=[];w.forEach(f=>f());dispatchEvent(new Event('mb-open'));
}
function lock(){S.removeItem('mb_s');S.removeItem('mb_u');graceUntil=0;show()}
const isOpen=()=>!!raw&&(!ui||ui.hidden||cancelable);
document.addEventListener('visibilitychange',()=>{if(!isOpen())return;if(document.hidden)keep();else if(!alive())lock()});
setInterval(()=>{if(!document.hidden&&isOpen())keep()},15e3);
/* Kamera, Dateiauswahl und Teilen-Menü: währenddessen nicht sperren */
document.addEventListener('click',e=>{if(e.target.matches?.('input[type=file]')){graceUntil=Date.now()+10*60e3;keep()}},true);
document.addEventListener('change',e=>{if(e.target.matches?.('input[type=file]'))graceUntil=0},true);

/* ---------- Oberfläche ---------- */
let ui=null,mode='open',pin='',first='',cancelable=false,autoBio=false;
const q=s=>ui.querySelector(s);
function build(){
 const st=document.createElement('style');st.textContent=`
#mbl{position:fixed;inset:0;z-index:2147483000;background:#0e1015;color:#eef0f5;display:flex;flex-direction:column;align-items:center;justify-content:center;padding:calc(env(safe-area-inset-top) + 20px) 24px calc(env(safe-area-inset-bottom) + 20px);gap:16px;font:16px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;overflow:auto}
#mbl[hidden],#mbl [hidden]{display:none!important}
#mbl img{width:76px;height:76px;border-radius:20px}
#mbl h1{margin:0;font:650 24px/1.2 system-ui,-apple-system,"Segoe UI",sans-serif;color:#eef0f5}
#mbl .s{margin:-8px 0 0;color:#9aa1b0;font-size:15px;text-align:center;min-height:1.4em;max-width:320px}
#mbl .d{display:flex;gap:14px;height:16px;margin:4px 0}
#mbl .d i{width:14px;height:14px;border-radius:50%;border:2px solid #4a5060}
#mbl .d i.on{background:#eef0f5;border-color:#eef0f5}
#mbl .d.err{animation:mbs .35s}@keyframes mbs{25%{transform:translateX(-8px)}75%{transform:translateX(8px)}}
#mbl button{font:inherit;color:inherit;border:0;cursor:pointer;background:none;-webkit-tap-highlight-color:transparent}
#mbl .p{display:grid;grid-template-columns:repeat(3,72px);gap:12px 22px}
#mbl .p button{width:72px;height:72px;min-height:0;padding:0;border-radius:50%;background:#1e222c;font-size:27px;font-weight:500;display:grid;place-items:center}
#mbl .p button:active{background:#2c3140}
#mbl .p .f{background:none;font-size:15px;color:#9aa1b0}
#mbl .b{padding:12px 22px;border-radius:999px;background:#4f6bff;color:#fff;font-weight:600}
#mbl .c{color:#9aa1b0;font-size:15px;padding:8px 14px}
dialog[data-mbh]{visibility:hidden}`;
 document.head.appendChild(st);
 ui=document.createElement('div');ui.id='mbl';ui.hidden=true;ui.setAttribute('role','dialog');ui.setAttribute('aria-label','Sperre');
 ui.innerHTML=`<img src="${new URL('icon-192.png',BASE)}" alt=""><h1></h1><p class="s" aria-live="polite"></p><div class="d"></div><button class="b" type="button" hidden>Mit ${BIO} entsperren</button><div class="p">${['1','2','3','4','5','6','7','8','9','ok','0','del'].map(k=>k==='del'?'<button class="f" type="button" data-k="del" aria-label="Löschen">⌫</button>':k==='ok'?'<button class="f" type="button" data-k="ok">OK</button>':`<button type="button" data-k="${k}">${k}</button>`).join('')}</div><button class="c" type="button" hidden>Abbrechen</button>`;
 document.body.appendChild(ui);
 q('.p').onclick=e=>{const b=e.target.closest('button');if(b)press(b.dataset.k)};
 q('.b').onclick=bioUnlock;q('.c').onclick=()=>{if(cancelable)hide()};
 addEventListener('keydown',e=>{if(ui.hidden)return;if(/^\d$/.test(e.key))press(e.key);else if(e.key==='Backspace')press('del');else if(e.key==='Enter')press('ok');else return;e.preventDefault();e.stopPropagation()},true);
}
const BASE=new URL('.',document.currentScript.src);
const sub=t=>{q('.s').textContent=t||''};
const dots=()=>{q('.d').innerHTML=Array.from({length:Math.max(mode==='set'?6:4,pin.length)},(_,i)=>`<i class="${i<pin.length?'on':''}"></i>`).join('')};
function shake(t){sub(t);pin='';dots();const d=q('.d');d.classList.remove('err');void d.offsetWidth;d.classList.add('err')}
function press(k){if(busy)return;if(k==='ok')return submit();if(k==='del')pin=pin.slice(0,-1);else if(pin.length<8)pin+=k;dots();if(mode==='open'&&pin.length===(+L.getItem('mb_len')||0))submit()}
function show(m){
 if(!ui)build();mode=m||(L.getItem('mb_vault')||L.getItem('k_pin')?'open':'set');cancelable=m==='set'&&!!raw&&!!S.getItem('mb_s');pin='';first='';
 document.querySelectorAll('dialog[open]').forEach(d=>{d.close();d.dataset.mbh='1'});
 ui.hidden=false;q('h1').textContent=mode==='open'?'Mein Bereich':cancelable?'Neue PIN':'PIN festlegen';
 sub(mode==='open'?'PIN eingeben':'6 bis 8 Ziffern, keine leichte wie 123456');dots();
 q('.b').hidden=!(mode==='open'&&L.getItem('mb_bio'));q('.c').hidden=!cancelable;
 if(mode==='open'&&L.getItem('mb_bio')&&!autoBio){autoBio=true;setTimeout(bioUnlock,300)}
}
function hide(){if(!ui)return;ui.hidden=true;cancelable=false;pin='';first='';autoBio=false;document.querySelectorAll('dialog[data-mbh]').forEach(d=>{delete d.dataset.mbh;if(d.innerHTML)d.showModal()})}
const weak=p=>/^(\d)\1+$/.test(p)||'01234567890123456789'.includes(p)||'98765432109876543210'.includes(p);
async function submit(){
 const v=pin;if(!v||busy)return;
 if(mode==='open'){
  const w=(+L.getItem('mb_wait')||0)-Date.now();if(w>0){shake(`Zu viele Versuche – noch ${Math.ceil(w/1000)} Sekunden`);return}
  busy=true;sub('Einen Moment …');
  try{const r=await fromPin(v);
   if(r){L.removeItem('mb_fails');L.removeItem('mb_wait');await accept(r)}
   else{const f=(+L.getItem('mb_fails')||0)+1;L.setItem('mb_fails',String(f));if(f>=5)L.setItem('mb_wait',String(Date.now()+(f>=8?5*60e3:30e3)));shake('Falsche PIN')}
  }catch(e){shake('Entsperren fehlgeschlagen: '+(e.message||e.name))}finally{busy=false}
  return;
 }
 if(!/^\d{6,8}$/.test(v)){shake('Bitte 6 bis 8 Ziffern');return}
 if(weak(v)){shake('Zu leicht zu erraten – bitte eine andere');return}
 if(!first){first=v;pin='';q('h1').textContent='PIN wiederholen';sub('');dots();return}
 if(first!==v){first='';q('h1').textContent='PIN festlegen';shake('Die PINs sind verschieden');return}
 busy=true;sub('Einen Moment …');
 try{if(!raw)raw=rnd(32);await saveVault(v);await accept(raw)}catch(e){shake('PIN konnte nicht gespeichert werden')}finally{busy=false}
}

/* ---------- Face ID / Fingerabdruck ---------- */
async function bioAvailable(){try{return!!(window.PublicKeyCredential&&await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable())}catch(e){return false}}
async function prfGet(id,salt){
 const a=await navigator.credentials.get({publicKey:{challenge:rnd(32),rpId:location.hostname,allowCredentials:[{type:'public-key',id:unb64(id)}],userVerification:'required',timeout:60000,extensions:{prf:{eval:{first:salt}}}}});
 return a?.getClientExtensionResults?.().prf?.results?.first||null;
}
async function bioSetup(){
 if(!raw)throw new Error('Bitte zuerst entsperren');
 const salt=rnd(32);
 const c=await navigator.credentials.create({publicKey:{challenge:rnd(32),rp:{name:'Mein Bereich',id:location.hostname},user:{id:rnd(16),name:'Mein Bereich',displayName:'Mein Bereich'},pubKeyCredParams:[{type:'public-key',alg:-7},{type:'public-key',alg:-257}],authenticatorSelection:{authenticatorAttachment:'platform',userVerification:'required',residentKey:'required'},timeout:60000,attestation:'none',extensions:{prf:{eval:{first:salt}}}}});
 const id=b64(c.rawId),x=c.getClientExtensionResults().prf;
 if(!x||x.enabled===false)throw new Error(`Dieses Gerät kann den Schlüssel nicht mit ${BIO} schützen. Bitte die PIN benutzen.`);
 const secret=x.results?.first||await prfGet(id,salt);
 if(!secret)throw new Error(`Dieses Gerät kann den Schlüssel nicht mit ${BIO} schützen. Bitte die PIN benutzen.`);
 const o=await seal(await prfKey(secret),raw);
 L.setItem('mb_bio',JSON.stringify({v:1,id,salt:b64(salt),iv:b64(o.iv),ct:b64(o.ct)}));
}
async function bioUnlock(){
 const o=json('mb_bio');if(!o||busy)return;busy=true;
 try{
  const secret=await prfGet(o.id,unb64(o.salt));if(!secret)throw new Error('prf');
  const r=new Uint8Array(await open(await prfKey(secret),{iv:unb64(o.iv),ct:unb64(o.ct)}));
  L.removeItem('mb_fails');L.removeItem('mb_wait');await accept(r);
 }catch(e){if(!ui.hidden)sub(e.name==='NotAllowedError'?`${BIO} abgebrochen – PIN eingeben oder Knopf antippen`:'Bitte PIN eingeben')}finally{busy=false}
}

/* ---------- Offline: Seiten auf dem Gerät vorhalten ---------- */
if('serviceWorker'in navigator)navigator.serviceWorker.register(new URL('sw.js',BASE),{scope:BASE.pathname}).catch(()=>{});

window.MB={
 BIO,lock,bioAvailable,bioSetup,
 hasBio:()=>!!L.getItem('mb_bio'),removeBio:()=>L.removeItem('mb_bio'),
 changePin:()=>show('set'),
 grace(ms){graceUntil=Date.now()+ms;keep()},
 async start(){
  if(S.getItem('mb_s')&&alive()&&L.getItem('mb_vault')){await accept(unb64(S.getItem('mb_s')));return}
  S.removeItem('mb_s');S.removeItem('mb_u');const p=new Promise(r=>waiters.push(r));show();return p;
 },
 async encText(t){const o=await seal(key,te.encode(t));return JSON.stringify({v:1,iv:b64(o.iv),ct:b64(o.ct)})},
 async decText(s){const o=JSON.parse(s);return td.decode(await open(key,{iv:unb64(o.iv),ct:unb64(o.ct)}))},
 async encBlob(b){const o=await seal(key,await b.arrayBuffer());return{mb:1,iv:o.iv,ct:o.ct,t:b.type||''}},
 async decBlob(o){return new Blob([await open(key,o)],{type:o.t})}
};
})();
