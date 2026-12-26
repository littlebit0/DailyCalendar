// 2안(두 단). 달력 아래에 하루 목록 판이 늘 붙어 있다. 공용 함수를 바꿔 끼우고, 모양이 다른 화면만 ov로 다시 그린다.
globalThis.DVV={L:'--acc:#14161A;--accT:#14161A;--soft:#ECEEF2',K:'--acc:#F5F5F7;--accT:#F5F5F7;--on:#14161A;--group:#1C1C1E;--surf:#2A2A2E;--fld:#3A3A40;--soft:#3A3A40;--line:#3C3C42'};
document.head.insertAdjacentHTML('beforeend','<style>.tod>.h .n{border-radius:8px}.e2{height:16px;gap:3px;padding-left:1px;font-size:11px;font-weight:600;white-space:nowrap;letter-spacing:-.05em;color:var(--ink)}.e2 i{width:3px;height:12px;border-radius:2px;background:var(--c);flex:none}.e2.f{color:var(--sub)}.wide .e2{font-size:13px;height:21px;gap:5px}.wide .e2 i{height:16px}</style>');
const V2=(()=>{
const R0=Object.fromEntries(R.filter(r=>["접근성","데스크톱"].includes(r.g)).map(r=>[r.n,r.f]));
const one={line,lineW,nav1,navA,evrow,lr,w7};
// 하루 일정은 왼쪽 색 막대와 검은 글자, 여러 날 일정은 끝이 둥근 막대
chip=e=>`<div class="${e[1]} fx e2 ${e[2]?'f':''}"><i></i><span class="${e[2]?'dn':''}">${e[0]}</span></div>`;
line=bar;
lineW=(q,x,w,a,b,y)=>bar(q,x,w,a,b,y).replace('height:16px;line-height:16px','height:19px;line-height:19px').replace('font-size:11px','font-size:13px');
const m2=h=>h.replace(/<(div|span) class="ch (\w+)( dn)?"( style="[^"]*")?>([^<]*)<\/\1>/g,(m,t,c,d,s,x)=>`<${t} class="${c} fx e2 ${d?'f':''}"${s||''}><i></i><span class="${d?'dn':''}">${x}</span></${t}>`);
w7=()=>m2(one.w7());
lr=(t,m,c,d)=>`<div class="fx ${c}" style="min-height:48px;gap:10px"><i style="width:3px;height:36px;border-radius:2px;background:var(--c);flex:none"></i><div class="gr"><div class="tt ${d?'isd':''}">${t}</div><div class="mt">${m}</div></div>${c==='hol'?'':chk({c,t,d})}</div>`;
// 하단 막대: 추가 단추는 하루 판에 있으므로 달력 화면에서는 뺀다
nav1=(s='월',fab=1)=>{const f=fab&&!['월','주','일'].includes(s),A=globalThis.AND,w=A?48:44;
const T=t=>A?`<div class="gr" style="display:flex;flex-direction:column;align-items:center;gap:2px;font-size:12px;font-weight:600;white-space:nowrap;letter-spacing:-.04em">${ic(t[1]===s&&ICON[t[0]+'-fill']?t[0]+'-fill':t[0])}${t[1]}</div>`:`<div class="t ${t[1]===s?'on':''}">${ic(t[1]===s&&ICON[t[0]+'-fill']?t[0]+'-fill':t[0])}${t[1]}</div>`;
const S=`<div class="fx" style="background:var(${A?'--surf':'--fld'});border-radius:24px;height:48px;padding:${A?0:2}px">${['주','월','일'].map(k=>`<div class="fx" style="width:${w}px;height:${w}px;border-radius:24px;justify-content:center;font-size:17px;font-weight:${k===s?700:600};${k===s?'background:var(--acc);color:var(--on)':''}">${k}</div>`).join('')}</div>`;
const B=T(NV[0])+S+T(NV[1])+T(NV[2]);
return A?`<div class="abs fx" data-n="하단 앱 바" style="left:0;right:0;bottom:0;height:90px;background:var(--group);padding:8px 12px 24px;z-index:8;gap:2px">${B}${f?`<div class="fx" style="width:56px;height:56px;border-radius:16px;background:var(--acc);color:var(--on);justify-content:center;flex:none">${ic('add',28)}</div>`:''}</div>`
:`<div class="nav glass" data-n="하단 바" style="left:12px;right:${f?82:12}px">${B}</div>${f?`<div class="fab abs" data-n="추가 버튼" style="right:12px;bottom:21px;width:62px;height:62px;z-index:8;box-shadow:0 6px 20px var(--sh)">${ic('add',28)}</div>`:''}`};
// 위쪽: 끔 / 계절 그림 / 오늘 카드
const top=(t='2026년 12월')=>status()+`<div class="abs fx" style="left:16px;top:58px;height:44px;font-size:22px;font-weight:800;letter-spacing:-.04em">${t}<span style="color:var(--sub)">${ic('keyboard_arrow_down')}</span></div><div class="abs fx" style="right:8px;top:58px"><div class="b44" style="font-weight:700">오늘</div>${tools()}</div>`;
const pic=()=>snow(250)+top9()+`<div class="sheet" style="top:172px;background:var(--bg);box-shadow:none"></div>`,card=()=>sun1().split('<div class="wd"')[0];
// 하루 목록 판
const hdr=(d='오늘',s='24일 목 · 음력 11.16',wx=1,a=1)=>`<div class="fx" style="padding:0 10px 0 16px;gap:8px;height:48px"><b style="font-size:22px;white-space:nowrap">${d}</b><span style="color:var(--sub);white-space:nowrap">${s}</span>${wx?`<span class="fx" style="color:var(--sub);font-size:13px;gap:3px;white-space:nowrap">${ic('weather_snowy',18)}-3° / 2°</span>`:''}<span class="gr"></span>${a?`<div class="fab" data-n="추가 버튼" style="width:44px;height:44px">${ic('add')}</div>`:''}</div>`;
const pan=(y,b='',h=hdr())=>`<div class="sheet" data-n="하루 목록 판" style="top:${y}px;background:var(--group);padding:12px 0 0;box-shadow:none;overflow:hidden"><div class="grab"></div>${h}${b}</div>`;
const cont=`<div class="fx school" style="margin:6px 16px 4px;height:44px;border-radius:14px;background:var(--surf);padding:0 6px 0 12px;gap:9px"><i style="width:3px;height:20px;background:var(--c);border-radius:2px"></i><b style="font-weight:600;white-space:nowrap">이어지는 일정 2</b><span class="gr mt" style="text-align:right">강의평가 · 계절수업</span>${ic('keyboard_arrow_down')}</div>`;
const open=`<div style="margin:6px 16px 4px;border-radius:14px;background:var(--surf);padding:0 14px 10px">${prog()}</div>`;
const E=[EV[2],EV[1],EV[0],EV[3]],mt=e=>e.m.replace(/^(19:00 – 21:00|종일) · /,'').replace('23:59 마감','마감');
const row2=(e,o='',r=`<div class="b44" style="color:var(--sub);margin-left:-8px">${ic('more_horiz')}</div>`)=>`<div class="fx ${e.c}" style="height:58px;padding:0 6px 0 16px;gap:10px;${o}"><span style="width:44px;font-weight:600;color:var(--sub);flex:none">${e.h}</span><i style="width:3px;height:40px;border-radius:2px;background:var(--c);flex:none"></i><div class="gr"><div class="tt ${e.d?'isd':''}">${e.t}</div><div class="mt">${mt(e)}</div></div>${chk(e)}${r}</div>`;
evrow=(e,more=1,h=58)=>`<div class="fx ${e.c}" style="height:${h}px;gap:10px;padding-left:8px"><i style="width:3px;height:40px;border-radius:2px;background:var(--c);flex:none"></i><div class="gr"><div class="tt ${e.d?'isd':''}">${e.t}</div><div class="mt">${e.m}</div></div>${chk(e)}${more?`<div class="b44" style="color:var(--sub);margin-left:-8px">${ic('more_horiz')}</div>`:''}</div>`;
const rows=(n=4)=>E.slice(0,n).map(e=>row2(e)).join('');
// 달력 높이: 한 달 크게 / 점으로 접음 / 한 주만
const big=(y,h,o={})=>wd(y-24)+weeks({h,per:line,p:17,k:'ln',ev:chip,...o},r=>y+r*h);
const vary=(y,H,o)=>wd(y-24)+H.map((h,r)=>week(r,{y:y+H.slice(0,r).reduce((a,b)=>a+b,0),h,per:line,p:17,k:'ln',ev:chip,max:1,...o})).join('');
const small=(y=134,sel)=>wd(y-24)+weeks({h:58,ev:0,wx:0,k:'ln',per:thin(),sel,head:d=>hd(d)+dots(d)},r=>y+r*58);
const one7=(y=134)=>wd(y-24)+week(3,{y,h:58,ev:0,wx:0,k:'ln',per:thin(),head:d=>hd(d)+dots(d)});
const full=()=>top()+big(134,117,{p:17.5})+pan(722);
const half=(b=cont+rows(),h,sel)=>top()+small(134,sel)+pan(428,b,h);
mOff=full;
base2=()=>half();
strip=()=>one7(134);
const N=(f,s='월')=>()=>f()+nav1(s)+home();
ov('캘린더','월 · 위쪽 화면 끔',N(full));
ov('캘린더','월 · 계절 그림',N(()=>pic()+vary(204,[84,100,104,110,120])+pan(722)));
ov('캘린더','월 · 오늘 카드',N(()=>card()+vary(267,[68,86,92,99,112],{base:27,p:16})+pan(724)));
add1('캘린더','두 단 · 달력 접음',N(()=>half()));
add1('캘린더','두 단 · 목록 크게',N(()=>top()+one7()+pan(196,open+rows())));
add1('캘린더','두 단 · 계절 그림 · 달력 접음',N(()=>pic()+small(204)+pan(498,cont+rows(3))));
add1('캘린더','두 단 · 계절 그림 · 목록 크게',N(()=>pic()+one7(204)+pan(266,open+rows())));
add1('캘린더','두 단 · 오늘 카드 · 달력 접음',N(()=>card()+small(267)+pan(561,cont+rows(2))));
add1('캘린더','두 단 · 오늘 카드 · 목록 크게',N(()=>card()+one7(267)+pan(329,open+rows())));
// 주·일
const block=(e,c,w,L,y,H)=>{const t=Math.min(e[3],22.4),h=Math.max(34,Math.min(e[4],24-t)/16*H-3);return `<div class="abs ${e[1]}" style="left:${L+c*w+2}px;width:${w-3}px;top:${y+(t-8)/16*H+2}px;height:${h}px;background:var(--b);border-radius:8px;border-left:3px solid var(--c);color:var(--t);font-size:12px;font-weight:600;line-height:15px;padding:3px 0 0 3px;letter-spacing:-.05em;overflow:hidden">${e[0].replace(' ','<br>')}</div>`};
wkS=()=>{const y=246,H=470,w=((globalThis.SW||402)-44)/7;let s=top()+wd(110,44,0)+week(3,{l:44,r:0,y:130,h:96,per:thin(31,5),wx:1,ev:e=>e[4]?'':chip(e),base:32,p:0,head:d=>`<div class="h"><span class="n">${d.l}</span></div>`}).replace(/<div class="mo">[^<]*<\/div>/g,'')+grid(y,H);
for(let c=0;c<7;c++)(SG[20+c]||[]).filter(e=>e[4]).forEach(e=>s+=block(e,c,w,44,y,H));
return s+`<div class="abs" style="left:${44+4*w}px;width:${w}px;top:${y+1.68/16*H}px;height:2px;background:var(--accT)"></div>`+pan(722)};
ov('캘린더','주 · 목록',N(()=>top()+one7()+pan(196,`<div style="padding:4px 8px 0 16px">${listW(0).replace(/^<div class="abs"[^>]*>/,'<div>')}</div>`,hdr('이번 주','20일 – 26일',0)),'주'));
dayS=()=>{const y=290,H=424,b=(e,t,h)=>`<div class="abs fx ${e.c}" style="left:48px;right:12px;top:${y+(t-8)/16*H+2}px;height:${h}px;background:var(--b);border-left:4px solid var(--c);border-radius:12px;padding-left:10px"><div class="gr"><div class="tt ${e.d?'isd':''}" style="${e.d?'':'color:var(--t)'}">${e.t}</div><div class="mt" style="${e.d?'':'color:var(--t)'}">${e.m}</div></div>${chk(e)}</div>`;
return top('12월 24일 목요일')+one7()+pills(202)+`<div class="abs fx teal" style="left:16px;right:12px;top:236px;height:44px;gap:8px"><span class="mt" style="width:28px">종일</span><i style="width:3px;height:22px;border-radius:2px;background:var(--c)"></i><span class="gr tt" style="font-size:15px">도서 반납</span>${chk(EV[2])}</div>`+grid(y,H)+b(EV[3],10,50)+b(EV[1],19,50)+b(EV[0],22,48)+`<div class="abs" style="left:44px;right:0;top:${y+1.68/16*H}px;height:2px;background:var(--accT)"></div>`+pan(722)};
ov('캘린더','일 · 목록',N(()=>top('12월 24일 목요일')+one7()+pan(196,open+rows()),'일'));
// 옮기기·오류·불러오기·안내
ov('캘린더','끌어서 날짜 옮기기',N(()=>top()+big(134,117,{p:17.5})+`<div class="abs" style="left:172px;top:368px;width:58px;height:117px;border:2px solid var(--accT);border-radius:10px"></div><div class="abs teal fx" data-n="들린 일정" style="left:164px;top:428px;gap:6px;background:var(--surf);color:var(--ink);border:1.5px solid var(--c);border-radius:9px;font-size:15px;font-weight:700;padding:6px 10px;box-shadow:0 8px 20px var(--sh)"><i style="width:3px;height:16px;border-radius:2px;background:var(--c)"></i>멘토링</div>`+pan(722,'',hdr('16일 수요일로 옮기기','',0,0))));
const none=()=>top()+wd(110)+weeks({h:117,k:'ln',ev:0,wx:0},r=>134+r*117);
ov('캘린더','불러오지 못함',N(()=>none()+pan(712,'',`<div class="fx" style="padding:4px 8px 0 16px;gap:10px"><span style="color:var(--warn)">${ic('cloud_off')}</span><div class="gr"><div style="font-size:15px;font-weight:700">일정을 불러오지 못했어요.</div><div class="mt">다시 시도해 주세요.</div></div><span class="fx" style="height:44px;padding:0 10px;font-weight:700">다시 시도</span></div>`)));
ov('캘린더','불러오는 중',N(()=>none()+[0,1,2,3,4].map(r=>[[[116,280],[4,390],[60,160],[4,330],[4,220]][r],[[60,108],[120,108],[4,108],[230,108],[60,108]][r]].map(([x,w],i)=>`<i class="abs" style="left:${x}px;width:${w}px;top:${166+r*117+i*20}px;height:12px;border-radius:6px;background:var(--line)"></i>`).join('')).join('')+pan(722)));
const inP=t=>`<div class="fx" data-n="알림 띠" style="margin:6px 16px 2px;min-height:52px;border-radius:14px;background:var(--ink);color:var(--bg);padding:7px 14px;font-size:15px;line-height:20px;font-weight:600">${t}</div>`;
ov('캘린더','저장됨 · 동기화 늦음',N(()=>half(inP('일정은 저장했어요. 다른 기기에는 조금 뒤에 반영돼요.')+cont+rows(3))));
ov('캘린더','템플릿 추가 못함',N(()=>half(inP('이 날짜에는 없는 시각이라 추가하지 못했어요. 시간을 직접 정해 주세요.')+cont+rows(3))));
// 일정
ov('일정','하루 시트',N(()=>half()));
ov('일정','일정 줄 메뉴',()=>half()+nav1()+`<div class="scrim"></div><div class="up2" style="left:0;right:0;top:600px;height:58px;background:var(--group)">${row2(EV[1])}</div><div class="up2" style="right:16px;width:236px;top:664px;background:var(--surf);border-radius:20px;overflow:hidden">${[['edit','수정'],['drag_indicator','순서 바꾸기'],['content_copy','템플릿으로 저장'],['delete','삭제']].map(([i,t],k)=>`<div class="fx" style="height:48px;padding:0 16px;font-size:17px;${k?'border-top:1px solid var(--line);':''}${k===3?'color:var(--del)':''}"><span class="gr">${t}</span>${ic(i,22)}</div>`).join('')}</div>`+home());
const grip=`<div class="b44" style="color:var(--sub);margin-left:-8px">${ic('drag_indicator')}</div>`;
ov('일정','끌어서 순서 바꾸기',N(()=>half(`<div class="mt" style="margin:8px 16px 6px">오른쪽 손잡이를 끌어 순서를 바꿔요.</div>`+[E[1],E[0],E[2],E[3]].map((e,i)=>row2(e,i===1?'margin:0 8px;padding:0 0 0 8px;background:var(--surf);border-radius:16px;box-shadow:0 6px 22px var(--sh);position:relative;z-index:3':'',grip)).join(''))));
ov('일정','하루 시트 · 일정 없음',N(()=>half(`<div style="margin-top:34px">${st4('event','일정이 없어요.','이 날짜에 할 일을 적어 두세요.','일정 추가')}</div>`,hdr('17일 목요일','음력 11.9',0),17)));
// 태블릿·데스크톱
ov('태블릿','iPad · 월',()=>pst+railW('캘린더')+`<div class="abs" style="left:88px;top:0;right:0;bottom:0">${topW('12월','2026')}${monW(944,126,166)}<div class="sheet" data-n="하루 목록 판" style="top:960px;background:var(--group);box-shadow:none;border-radius:30px 30px 0 0"><div class="grab" style="left:454px"></div><div style="padding:14px 14px 0 8px">${hdr()}</div><div style="display:flex;gap:28px;padding:14px 24px"><div style="flex:1">${sec('이어지는 일정')}${prog()}</div><div class="card" style="flex:1.2;padding:8px 0">${rows()}</div></div></div></div><div class="hm" style="left:366px;width:300px"></div>`,1032,1376);
dayP=()=>`<div class="fx"><div class="gr"><div style="font-size:24px;font-weight:700">24일 목요일</div><div class="mt">오늘 · 음력 11.16 · 눈 -3° / 2°</div></div>${add_()}</div>${sec('이어지는 일정')}${prog()}<div style="margin:8px -8px">${E.map(e=>evrow({...e,m:e.m.replace(/^(19:00) – 21:00/,'$1').replace('LMS 과제','과제')},0,62).replace('padding-left:8px','padding-left:8px;gap:8px')+'').map(h=>h.replace(/<\/div>$/,`<span class="b32" style="color:var(--sub)">${ic('more_horiz',20)}</span></div>`)).join('')}</div>`;
const right=`position:absolute;left:960px;right:0;top:0;bottom:0;background:var(--group);padding:14px 18px`;
dsk=(o='')=>side()+`<div class="abs" style="left:236px;top:0;width:724px;bottom:0;overflow:hidden;border-left:1px solid var(--line)">${barD(16,'12월','2026')}<span class="b32">${ic('search',20)}</span><span class="b32">${ic('tune',20)}</span></div>${monW(724,84,143,{p:20,max:2,sel:24})}</div><div data-n="하루 목록 판" style="${right}">${dayP()}</div>`+o;
ov('데스크톱','주 1280×800',()=>{const L=52,Wd=724,w=(Wd-L)/7,y=196,H=590;let s=`<div class="abs wide" style="left:0;top:0;width:${Wd}px;height:800px">${wd(58,L)}${week(3,{W:Wd,l:L,y:78,h:118,per:lineW,p:22,base:36,wx:1,ev:e=>e[4]?'':chip(e)}).replace(/<div class="mo">[^<]*<\/div>/g,'')}</div>`+grid(y,H,L);
for(let c=0;c<7;c++)(SG[20+c]||[]).filter(e=>e[4]).forEach(e=>{const t=Math.min(e[3],22.4),h=Math.max(44,Math.min(e[4],24-t)/16*H-3);s+=`<div class="abs ${e[1]}" style="left:${L+c*w+3}px;width:${w-6}px;top:${y+(t-8)/16*H+2}px;height:${h}px;background:var(--b);border-radius:8px;border-left:4px solid var(--c);color:var(--t);font-size:15px;font-weight:600;padding:4px 6px;overflow:hidden;white-space:nowrap">${e[0]}<div style="font-size:12px;font-weight:500">${e[0]==='결과 제출'?'23:59':e[3]+':00'}</div></div>`});
return side()+`<div class="abs" style="left:236px;top:0;width:724px;bottom:0;overflow:hidden;border-left:1px solid var(--line)">${barD(16,'12월','20일 – 26일',1,1)}<span class="b32">${ic('search',20)}</span><span class="b32">${ic('tune',20)}</span></div>${s}<div class="abs" style="left:${L+4*w}px;width:${w}px;top:${y+1.68/16*H}px;height:2px;background:var(--accT)"></div></div><div data-n="하루 목록 판" style="${right}">${dayP()}</div>`},1280,800);
ov('데스크톱','좁은 창 900×800',()=>R0['좁은 창 900×800']().replace(monW(836,84,143,{p:20,max:2}),monW(836,84,124,{p:20,max:1})+pan(708).replace('class="grab"','class="grab" style="left:400px"')),900,800);
ov('데스크톱','좁은 창 480×800',()=>R0['좁은 창 480×800']().replace(weeks({W:480,h:131,per:line,k:'ln',ev:chip,max:2},r=>76+r*131),vary(76,[96,106,112,120,126],{W:480,p:18}).replace(/^<div class="wd".*?<\/div>/,'')).replace('<div class="up2"',pan(640,'',hdr('오늘','24일 목 · 음력 11.16',1,0)).replace('class="grab"','class="grab" style="left:222px"')+'<div class="up2"'),480,800);
// 접근성
const plus=`<div class="fab" data-n="추가 버튼" style="width:52px;height:52px;border-radius:26px">${ic('add',30)}</div>`;
ov('접근성','더 크게 · 월',()=>R0['더 크게 · 월']().replace('<div class="abs" style="left:16px;right:16px;top:470px"><div style="font-size:30px;font-weight:800">24일 목요일</div>',`<div class="sheet" data-n="하루 목록 판" style="top:462px;background:var(--group);box-shadow:none"><div class="grab"></div></div><div class="abs" style="left:16px;right:16px;top:480px"><div class="fx" style="height:56px"><span class="gr" style="font-size:30px;font-weight:800">24일 목요일</span>${plus}</div>`));
ov('접근성','더 크게 · 하루',()=>`<div class="gb"></div>`+R0['더 크게 · 하루']().replace('<div style="font-size:42px;font-weight:800;letter-spacing:-.04em">24일 목요일</div>',`<div class="fx"><span class="gr" style="font-size:42px;font-weight:800;letter-spacing:-.04em">24일 목요일</span>${plus}</div>`));
// 위젯·분류 편집·기준
const wrap=(g,n,f)=>{const r=R.find(r=>r.g===g&&r.n===n),o=r.f;r.f=()=>f(o())};
wrap('설정','분류 편집',m2);
Object.assign(TK.K.find(r=>r[0]==='보조 글자'),{2:'#2A2A2E'});Object.assign(TK.K.find(r=>r[0]==='강조 글자'),{2:'#3A3A40'});
wrap('기준','색·글자·부품',h=>m2(h).replace('점은 시작, 빈 점은 끝이에요. 점이 없으면 앞뒤 주로 이어져요.','왼쪽 색 막대가 분류예요. 여러 날 일정은 끝이 둥글고, 앞뒤 주로 이어지면 곧게 잘려요.'));
RV.find(r=>r[0]==='색만으로 구분하지 않기')[2]='완료는 체크와 취소선, 여러 날 일정은 둥근 끝과 곧은 끝';
Object.assign(RV.find(r=>r[0]==='여러 날 일정'),{1:'다른 일정과 섞이지 않기',2:"얇은 막대 하나로 그리고, 목록에서는 '이어지는 일정' 한 줄로 모음"});
Object.assign(mv.find(r=>r[0]==='위쪽 화면 접기'),{1:'목록 판을 올려도 그림은 남고 달력만 접힘',2:'목록 판과 같이 움직임',3:'접힌 상태로 시작'});
mv.splice(0,2,['목록 판 올리기','손잡이를 끄는 만큼 달력이 한 달, 점, 한 주 순서로 접힘','감쇠 1.0 · 0.35초','바로 바뀜 (흐려짐 0.15초)'],['목록 판 내리기','손가락을 그대로 따라오고 가장 가까운 높이에서 멈춤','감쇠 0.8 · 0.35초','흐려지며 바뀜']);
wrap('기준','움직임',h=>h.replace('누른 칸에서 커지는 시트','판을 끌면 접히는 달력').replace('끌어서 닫기와 함께 쓰려면 직접 만든 화면 전환이 필요해요.','판과 달력이 같은 손가락을 따라 함께 움직여야 해요.').replace('아래에서 올라오는 시트','세 높이 중 하나로 바로 바뀌는 판'));
return {};
})();
