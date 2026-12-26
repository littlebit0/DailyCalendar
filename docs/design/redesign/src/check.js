// 글자 크기, 대비, 가려짐, 잘림 검사
function check(name){const bad=[];let n=0,min=99;const P=s=>{const m=s.match(/[\d.]+/g).map(Number);if(s.startsWith('color('))return[m[0]*255,m[1]*255,m[2]*255,m[3]??1];return[m[0],m[1],m[2],m[3]??1]};
const Lm=c=>{const f=c.slice(0,3).map(v=>(v/=255)<=.03928?v/12.92:((v+.055)/1.055)**2.4);return .2126*f[0]+.7152*f[1]+.0722*f[2]};const mix=(a,b)=>[0,1,2].map(i=>a[i]*a[3]+b[i]*(1-a[3])).concat(1);
const w=document.createTreeWalker(document.querySelector('.row'),4);let t;const names=['월 밝음','하루 밝음','월 어두움','하루 어두움'];const scr=[...document.querySelectorAll('.s')];
while(t=w.nextNode()){if(!t.data.trim())continue;const e=t.parentElement,r=document.createRange();r.selectNodeContents(t);const q=r.getBoundingClientRect(),cs=getComputedStyle(e);if(cs.display==='none'||!q.width)continue;const s=e.closest('.s');if(!s)continue;const sr=s.getBoundingClientRect(),id=(name||names[scr.indexOf(s)])+' "'+t.data.trim().slice(0,14)+'"';
const x=q.left+Math.min(q.width/2,20),y=q.top+q.height/2;if(y>sr.bottom-8)continue;const st=document.elementsFromPoint(x,y);const k=st.indexOf(e);if(k<0){bad.push('잘림 '+id);continue}
const top=st.slice(0,k).find(o=>!e.contains(o)&&!o.contains(e)&&P(getComputedStyle(o).backgroundColor)[3]>.4);if(top){if(!top.closest('.nav,.fab,.sheet,.up2,.up,.scrim'))bad.push('가려짐 '+id);continue}
n++;const z=parseFloat(cs.fontSize);min=Math.min(min,z);if(z<11)bad.push('작은 글자 '+z+' '+id);
let bg=[0,0,0,1],unk=0;for(const o of st.slice(k).reverse()){const c=getComputedStyle(o);if(o.closest('svg'))unk=1;const p=P(c.backgroundColor);if(p[3]>0){bg=mix(p,bg);if(p[3]===1)unk=0}}
const fg=mix(P(cs.color),bg),a=Lm(fg),b=Lm(bg),ra=(Math.max(a,b)+.05)/(Math.min(a,b)+.05),big=z>=24||(z>=18.6&&+cs.fontWeight>=700);if(!unk&&ra<(big?3:4.5))bad.push('대비 '+ra.toFixed(2)+' '+id);
let h=e;while(h&&h!==s){if(getComputedStyle(h).overflow==='hidden'){const hr=h.getBoundingClientRect();if(q.right>hr.right+1.5||q.bottom>hr.bottom+3)bad.push('잘림 '+id);break}h=h.parentElement}
if(q.right>sr.right-0)bad.push('화면 밖 '+id)}
return {n,min,bad:[...new Set(bad)]}}
