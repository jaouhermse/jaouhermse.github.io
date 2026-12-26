// Erzeugt die Kalender-Abos (60 Tage, Erinnerung 15 Minuten vorher). Aufruf: node gebet/kalender.js
const fs=require('fs'),path=require('path'),adhan=require('./adhan.js');require('./moscheen.js');
const P=[['fajr','Fajr','الفجر'],['dhuhr','Dhuhr','الظهر'],['asr','Asr','العصر'],['maghrib','Maghrib','المغرب'],['isha','Isha','العشاء']],O={Regensburg:[49.0134,12.1016],'Nürnberg':[49.4521,11.0767]};
const u=d=>d.toISOString().replace(/[-:]|\.\d+/g,''),x=s=>s.replace(/[\\;,]/g,'\\$&').replace(/\n/g,'\\n');
const fold=l=>{let r='',b=0;for(const c of l){const z=Buffer.byteLength(c);if(b+z>73){r+='\r\n ';b=1}r+=c;b+=z}return r};
const [y,m,d]=new Intl.DateTimeFormat('en-CA',{timeZone:'Europe/Berlin',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date).split('-').map(Number);
MOSCHEEN.forEach((q,i)=>{const c=new adhan.Coordinates(...O[q[1].split(' ').pop()]),map='https://www.google.com/maps/dir/?api=1&destination='+encodeURIComponent(q[0]+', '+q[1]);
const o=['BEGIN:VCALENDAR','VERSION:2.0','PRODID:-//Mein Gebet//DE','CALSCALE:GREGORIAN','X-WR-CALNAME:Gebet '+q[0],'REFRESH-INTERVAL;VALUE=DURATION:P1D','X-PUBLISHED-TTL:P1D'];
for(let n=0;n<60;n++){const day=new Date(y,m-1,d+n,12),p=adhan.CalculationMethod.MuslimWorldLeague();p.highLatitudeRule=adhan.HighLatitudeRule.recommended(c);const t=new adhan.PrayerTimes(c,day,p);
for(const [k,a,b] of P){const w=k=='dhuhr'&&day.getDay()==5?a+' (Freitagsgebet)':a;o.push('BEGIN:VEVENT','UID:'+u(day).slice(0,8)+'-'+k+'@mein-gebet','DTSTAMP:'+u(new Date),'DTSTART:'+u(t[k]),'DURATION:PT10M','SUMMARY:'+w+' '+b,'LOCATION:'+x(q[0]+', '+q[1]),'DESCRIPTION:'+x('Route zur Moschee:\n'+map),'URL:'+map,'TRANSP:TRANSPARENT','BEGIN:VALARM','ACTION:DISPLAY','TRIGGER:-PT15M','DESCRIPTION:'+w+' in 15 Minuten','END:VALARM','END:VEVENT')}}
o.push('END:VCALENDAR');fs.writeFileSync(path.join(__dirname,'kalender',FEEDS[i]+'.ics'),o.map(fold).join('\r\n')+'\r\n')});
