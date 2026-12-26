// 3안 두루마리: 작은 달력은 자리 찾기, 아래로 날짜별 목록이 이어진다. one4.js 뒤에 불러와 1안 화면 함수를 바꾼다.
globalThis.DVV={L:D[11].vL+';--acc:#14161A;--accT:#14161A;--on:#fff;--mk:#FFD84D;--hl:#FFD84D',K:D[11].vK+';--acc:#FFD84D;--accT:#FFD84D;--on:#14161A;--mk:#FFD84D;--hl:#7A6414'};
document.head.insertAdjacentHTML('beforeend','<style>.s .tod>.h .n{background:var(--mk);color:#14161A!important;border-radius:4px}.s:has([data-n="하루 시트"]) [data-n="날짜별 목록"]{display:none}.s .wide .wx{bottom:auto;top:7px}</style>');
const F3=(g,n)=>R.find(r=>r.g===g&&r.n===n).f, MK='background:var(--mk);color:#14161A';
const hl=t=>`<span style="position:relative;display:inline-block"><i class="abs" style="left:-3px;right:-3px;bottom:3%;height:46%;background:var(--hl);border-radius:3px"></i><span style="position:relative">${t}</span></span>`;
const yel=s=>s.replaceAll('background:var(--acc);color:var(--on)',MK).replaceAll('background:#fff;color:#14161A',MK).replace(/style="[^"]*--mk[^"]*"/g,m=>m.replace(/border-radius:\d+px/,'border-radius:4px'));
// [날짜, 요일, 음력, 일정[제목, 설명, 분류, 완료], 날짜 색, 날씨]
const DY={
21:['21','월','11.13',[['멘토링','15:00 – 17:00 · 모임','teal']]],
22:['22','화','11.14',[['종강 모임','18:00 – 21:00 · 개인','pers']]],
23:['23','수','11.15',[['병원','10:00 – 11:00 · 개인','pers']]],
24:['24','목','11.16',[['프로젝트 결과 제출','23:59 마감 · LMS 과제 · 미제출','basic'],['저녁 약속','19:00 – 21:00 · 성수역 3번 출구','pers'],['도서 반납','종일 · 중앙도서관 · 모임','teal'],['취업 특강 시청','LMS 강의 · 학습 100%','basic',1]],'','weather_snowy'],
25:['25','금','11.17',[['성탄절','공휴일','hol'],['가족 저녁','18:00 – 21:00 · 개인','pers']],'color:var(--sun)','cloud'],
26:['26','토','11.18',[['부산 여행','28일까지 · 3일 · 개인','pers']],'color:var(--sat)','partly_cloudy_day'],
28:['28','월','11.20',[['수업 OT','09:00 – 12:00 · 기본','basic']],'','sunny'],
30:['30','수','11.22',[['인턴 지원 마감','D-6 · 17:00 · 기본','basic']],'','cloud'],
31:['31','목','11.23',[['송년회','19:00 – 23:00 · 개인','pers']]],
32:['1','금','11.24',[['신정','1월 1일 · 공휴일','hol']],'color:var(--sun)']};
const it3=(e,z,h)=>`<div class="fx ${e[2]}" style="min-height:${h}px;gap:4px"${e[0]==='저녁 약속'?' data-n="저녁 약속 줄"':''}><div class="gr"><div class="tt ${e[3]?'isd':''}" style="font-size:${z}px;line-height:${z+5}px">${e[0]}</div><div class="mt" style="${z>18?'font-size:15px;line-height:20px':''}">${e[1]}</div></div>${e[2]==='hol'?'':chk({c:e[2],t:e[0],d:e[3]})}</div>`;
// n: 오늘 보여 줄 개수. 나머지는 한 줄로 접는다.
const days3=(ks,n=4,z=17,h=44)=>ks.map(k=>{const d=DY[k],t=k===24,l=t?d[3].slice(0,n):d[3];return roll(t?`<span style="${MK};display:inline-block;line-height:27px;padding:0 5px;border-radius:4px;margin-left:-5px">24</span>`:d[0],d[1],d[2],l.map(e=>it3(e,z,h)).join('')+(t&&n<4?`<div class="fx" style="height:44px;font-size:15px;font-weight:600;color:var(--accT)"><span class="gr">${n===3?'완료한 일정 1개 보기':'2개 더 보기'}</span>${ic('keyboard_arrow_down')}</div>`:''),d[4]||'',d[5])}).join('');
const mini3=(y,o={})=>{const l=o.l??12,h=o.h||44;return `<div class="abs" data-n="작은 달력" style="left:${l}px;${o.w?`width:${o.w}px`:`right:${l}px`};top:${y}px">${(o.rows||[0,1,2,3,4]).map(r=>`<div class="fx" style="height:${h}px;${r===3?`background:var(--group);border-radius:${Math.min(16,h/2)}px`:''}">${W.map((_,c)=>{const d=day(r*7+c);return `<div class="${d.cls}" style="flex:1;height:${h}px;padding-top:${(h-32)/2}px;text-align:center;${o.sel===d.d?'box-shadow:inset 0 0 0 2px var(--accT);border-radius:10px':''}"><div class="n n0" style="font-size:17px;line-height:22px;margin:0 auto;width:32px;${d.tod?MK+'!important;border-radius:4px;font-weight:700':''}">${d.l}</div><div class="fx" style="justify-content:center;gap:3px;height:9px;padding-top:2px">${o.ev===0?'':d.ev.map(e=>`<i class="${e[1]}" style="width:6px;height:6px;border-radius:3px;${e[2]?'border:1.5px solid var(--c)':'background:var(--c)'}"></i>`).join('')}</div></div>`}).join('')}</div>`).join('')}</div>`};
const term=(y,l=12)=>`<div class="abs fx" data-n="이어지는 일정" style="left:${l}px;right:${l}px;top:${y}px;gap:6px">${longs().map(q=>`<div class="gr ${q[1]}" style="background:var(--b);color:var(--t);border-radius:10px;height:30px;line-height:30px;padding:0 10px;font-size:13px;font-weight:600;white-space:nowrap">${q[0]} · ${q[5]}</div>`).join('')}</div>`;
const lst=(y,b)=>`<div class="abs" data-n="날짜별 목록" style="left:16px;right:8px;top:${y}px">${b}</div>`;
// --- 휴대폰 캘린더
const cal3=(o)=>status()+head1('12월','2026')+wd(110,12,12)+mini3(130,o);
mOff=(o={})=>cal3(o)+term(356)+lst(394,days3(o.short?[24,25]:[24,25,26],3));
base2=(d=24)=>mOff({sel:d});
const under=(y,ks,n)=>wd(y,12,12)+mini3(y+20)+term(y+246)+lst(y+282,days3(ks,n));
ov('캘린더','월 · 계절 그림',Mn(()=>snow(250)+top9()+`<div class="sheet" style="top:156px;box-shadow:0 -2px 14px var(--sh)"></div>`+under(164,[24,25,26],2)));
const card3=()=>sun1().split('<div class="wd"')[0];
ov('캘린더','월 · 오늘 카드',Mn(()=>card3()+under(243,[24,25],2)));
const wh=s=>s.replaceAll('var(--sub)','#fff').replaceAll('var(--accT)','#fff').replaceAll('class="abs fx" style="','class="abs fx" style="color:#fff;');
const wk3=y=>wd(y,12,12)+mini3(y+20,{rows:[3]})+term(y+70);
add1('캘린더','두루마리 · 목록 올림',Mn(()=>status()+head1('12월','2026')+wk3(110)+lst(220,days3([24,25,26,28,30],4))));
add1('캘린더','두루마리 · 그림 접힘',Mn(()=>`<div class="abs" style="left:0;right:0;top:0;height:118px;overflow:hidden">${snow(250)}</div>`+status('#fff')+wh(head1('12월','2026'))+wk3(128)+lst(238,days3([24,25,26,28,30],4))));
add1('캘린더','두루마리 · 오늘 카드 접힘',Mn(()=>`<div class="abs" style="left:0;right:0;top:0;height:144px;background:var(--hero)"></div>`+status('#fff')+wh(head1('24일','목요일'))+`<div class="abs" style="left:16px;top:107px;color:#fff;font-size:15px;line-height:24px">다음 일정 · 19:00 <b>저녁 약속</b></div>`+wk3(152)+lst(262,days3([24,25,26,28],4))));
// --- 주·일
strip=(y=130)=>wd(110,12,12)+mini3(y,{rows:[3]});
pills=y=>term(y-14);
listW=()=>term(180)+lst(218,days3([21,22,23,24,25,26],4));
{const f=wkS,x=c=>44+c*358/7+1;wkS=()=>{const s=f();return status()+head1('12월','2026')+wd(110,44,0)+mini3(130,{rows:[3],l:44,w:358})+term(178)+[[5,'성탄절','hol'],[6,'부산 여행','pers']].map(([c,t,k])=>`<div class="abs ${k}" style="left:${x(c)}px;width:49px;top:211px;height:20px;line-height:20px;background:var(--b);color:var(--t);border-radius:5px;font-size:11px;font-weight:600;letter-spacing:-.05em;text-align:center;white-space:nowrap">${t}</div>`).join('')+s.slice(s.indexOf('<span class="abs" style="left:6px;'))}}
dl=roll;TD=`<span style="${MK};display:inline-block;line-height:27px;padding:0 5px;border-radius:4px;margin-left:-5px">24</span>`;
const big3=(e,more=1)=>`<div class="fx ${e.c}" style="border-top:1px solid var(--line);min-height:76px;gap:4px"><div class="gr"><div class="${e.d?'isd':''}" style="font-size:20px;font-weight:600;line-height:26px">${e.t}</div><div class="mt" style="font-size:15px;line-height:20px">${e.m}</div></div>${chk(e)}${more?`<div class="b44" style="color:var(--sub);margin-left:-8px">${ic('more_horiz')}</div>`:''}</div>`;
ov('캘린더','일 · 목록',Mn(()=>status()+head1('12월','2026')+strip()+`<div class="abs" style="left:16px;right:8px;top:194px"><div style="font-size:30px;font-weight:800;letter-spacing:-.03em">${hl('24일 목요일')}</div><div class="mt" style="font-size:15px;margin:4px 0 14px">음력 11.16 · 눈 -3° / 2°</div><div style="padding-right:8px">${sec('이어지는 일정')}${prog()}</div><div style="height:12px"></div>${EV.map(e=>big3(e)).join('')}</div>`,'일'));
const up3=[['오늘','24일 목요일',[['종일','도서 반납','중앙도서관 · 모임','teal'],['19:00','저녁 약속','성수역 3번 출구 · 개인','pers'],['23:59','프로젝트 결과 제출','LMS 과제 · 미제출','basic']]],['내일','25일 금요일 · 성탄절',[['18:00','가족 저녁','21:00까지 · 개인','pers']]],['이번 주','',[['26일 토','부산 여행','28일까지 · 3일 · 개인','pers']]],['다음 주','',[['28일 월','수업 OT','09:00 – 12:00 · 기본','basic'],['30일 수','인턴 지원 마감','D-6 · 17:00 · 기본','basic'],['31일 목','송년회','19:00 – 23:00 · 개인','pers']]]];
quick=()=>status()+head1('빠른 보기').replace(/<svg[\s\S]*?<\/svg>/,'')+`<div class="abs" style="left:16px;right:8px;top:106px"><div class="mt" style="font-size:15px">다가오는 일정 8개</div>${up3.map(([t,s,l],i)=>`<div class="fx" style="height:42px;gap:10px;margin-top:${i?6:4}px"><b style="font-size:22px">${i?t:hl(t)}</b><span class="mt" style="font-size:15px">${s}</span></div>`+l.map(([a,b,m,c])=>`<div class="fx ${c}" style="height:54px;gap:8px;border-top:1px solid var(--line)"><span style="width:56px;font-size:15px;font-weight:600;color:var(--sub)">${a}</span><div class="gr"><div class="tt" style="font-size:19px;line-height:24px">${b}</div><div class="mt">${m}</div></div>${chk({c,t:b})}</div>`).join('')).join('')}</div>`;
ov('캘린더','끌어서 날짜 옮기기',()=>mOff({short:1}).replace('data-n="저녁 약속 줄"','data-n="옮기는 일정의 원래 자리"').replace(/(<div class="fx pers" style=")(min-height:44px;gap:4px" data-n="옮기는)/,'$1opacity:.4;$2')+nav1()+`<div class="abs" data-n="놓을 날짜" style="left:174px;top:218px;width:54px;height:44px;border:2px solid var(--accT);border-radius:10px"></div><div class="up2 pers" data-n="들린 일정" style="left:186px;top:256px;background:var(--b);color:var(--t);border:1.5px solid var(--c);border-radius:9px;font-size:17px;font-weight:700;padding:8px 14px;box-shadow:0 8px 20px var(--sh)">저녁 약속</div><div class="up2" style="left:101px;right:101px;bottom:96px;height:44px;border-radius:20px;background:var(--ink);color:var(--bg);display:flex;align-items:center;justify-content:center;font-size:15px;font-weight:600">16일 수요일로 옮기기</div>`+home());
ov('캘린더','불러오지 못함',()=>cal3({ev:0})+`<div class="up2" style="left:16px;right:16px;top:372px;background:var(--surf);border-radius:20px;box-shadow:0 0 0 1px var(--line),0 6px 24px var(--sh);padding:14px 8px 14px 16px;display:flex;align-items:center;gap:10px"><span style="color:var(--warn)">${ic('cloud_off')}</span><div class="gr"><div style="font-size:15px;font-weight:700">일정을 불러오지 못했어요.</div><div class="mt">다시 시도해 주세요.</div></div><span class="fx" style="height:44px;padding:0 10px;color:var(--accT);font-weight:700">다시 시도</span></div>`+nav1()+home());
ov('캘린더','불러오는 중',()=>cal3({ev:0})+lst(364,[[180,130],[140,90],[210,150],[120,100],[190,140]].map(([a,b])=>`<div class="fx" style="height:80px;border-top:1px solid var(--line);gap:36px"><i style="width:32px;height:32px;border-radius:8px;background:var(--line)"></i><div><i style="display:block;width:${a}px;height:16px;border-radius:8px;background:var(--line)"></i><i style="display:block;width:${b}px;height:12px;border-radius:6px;background:var(--line);margin-top:9px"></i></div></div>`).join(''))+nav1()+home());
[['저장됨 · 동기화 늦음','일정은 저장했어요. 다른 기기에는 조금 뒤에 반영돼요.'],['템플릿 추가 못함','이 날짜에는 없는 시각이라 추가하지 못했어요. 시간을 직접 정해 주세요.']].forEach(([n,t])=>ov('캘린더',n,()=>mOff({short:1})+nav1()+toast(t)+home()));
dayH=dayH.replace('24일 목요일',hl('24일 목요일')).replace('<div class="mt"','<div class="mt" style="margin-top:3px"');
// --- 넓은 화면
lineW=(...a)=>bar(...a).replace('font-size:11px','font-size:13px').replace('height:16px;line-height:16px','height:19px;line-height:19px');
const wide3=(x,w,top,b)=>`<div class="abs" data-n="날짜별 목록" style="left:${x}px;width:${w}px;top:${top}px">${b}</div>`;
const pane3=(x,w,y,h)=>`<div class="abs wd" style="left:${x}px;width:${w}px;right:auto;top:${y}px">${W.map(k=>`<span>${k}</span>`).join('')}</div>`+mini3(y+24,{l:x,w,h});
const DS=[24,25,26,28,30,31];
ov('태블릿','iPad · 월',()=>pst+railW('캘린더')+`<div class="abs" style="left:88px;top:0;right:0;bottom:0">${topW('12월','2026')}${pane3(24,336,116,52)}<div class="abs card" style="left:24px;width:336px;top:424px;background:var(--group);padding:8px 16px 14px">${sec('이어지는 일정')}${prog()}</div><div class="abs card" style="left:24px;width:336px;top:592px;background:var(--group);padding:18px 16px"><div style="font-size:24px;font-weight:700">${hl('24일 목요일')}</div><div class="mt" style="font-size:15px;margin:6px 0 14px">음력 11.16 · 눈 -3° / 2°</div><div class="mt">다음 일정 · 19:00</div><div style="font-size:20px;font-weight:700;margin-top:2px">저녁 약속</div><div class="mt" style="font-size:15px">성수역 3번 출구</div></div>${wide3(396,524,108,days3([21,22,23,...DS,32],4,20,56))}</div><div class="hm" style="left:366px;width:300px"></div>`,1032,1376);
monW=(W2,top)=>W2>800?pane3(16,280,top-26,36)+`<div class="abs" style="left:16px;width:280px;top:${top+194}px">${sec('이어지는 일정')}${prog()}</div>`+wide3(328,W2-344,top-26,days3(DS)):wide3(20,W2-40,top-26,days3(DS));
const F480=F3('데스크톱','좁은 창 480×800');
ov('데스크톱','좁은 창 480×800',()=>{const s=F480();return s.replace(/<div class="abs" style="left:0;top:0;width:480px;height:730px">[\s\S]*?(<div class="up2")/,()=>pane3(12,456,52,34)+term(254)+lst(292,days3([24,25,26,28],4))+'<div class="up2"')});
const o2=dayP;dayP=m=>o2(m).replace('24일 목요일',hl('24일 목요일'));
{const f=F3('설정','위쪽 화면');ov('설정','위쪽 화면',()=>f().replace('끄면 달력이 더 크게 보여요.','끄면 목록이 더 길게 보여요.'))}
// --- 접근성·위젯
[mg,w7,mm].forEach((f,i)=>{const g=(...a)=>yel(f(...a));i===0?mg=g:i===1?w7=g:mm=g});
['더 크게 · 월','더 크게 · 하루'].forEach(n=>{const f=F3('접근성',n);ov('접근성',n,()=>f().replace('24일 목요일',hl('24일 목요일')))});
{const f=F3('접근성','고대비 · 투명도 줄임');ov('접근성','고대비 · 투명도 줄임',()=>f().replace('style="inset:0;',`style="${DVV[globalThis.MD||'L']};inset:0;`))}
[['위젯','잠금화면 월간 배경'],['설정','잠금화면 월간 캘린더']].forEach(([g,n])=>{const f=F3(g,n);ov(g,n,()=>yel(f()))});
// --- 기준
TK.L.splice(5,0,['오늘 형광펜','#14161A','#FFD84D']);
TK.K[3]=['강조 글자','#FFD84D','#34343A'];TK.K[4]=['강조 버튼','#14161A','#FFD84D'];TK.K.splice(5,0,['오늘 제목','#F5F5F7','#7A6414']);
{const f=F3('기준','색·글자·부품');ov('기준','색·글자·부품',()=>f().replace(/<div style="position:relative;height:66px[\s\S]*?이어져요\.<\/div>/,()=>`<div style="position:relative;height:52px;margin-top:14px">${mini3(0,{l:0,rows:[3]})}</div><div style="position:relative;height:40px">${term(0,0)}</div><div class="mt" style="white-space:normal">작은 달력의 점은 일정, 빈 점은 완료한 일정이에요. 오늘은 노란 형광펜으로 표시해요.</div>`))}
const row3=(a,k,v)=>{const r=a.find(x=>x[0]===k);if(!r)throw Error('없는 줄 '+k);Object.assign(r,v)};
row3(mv,'하루 시트 열기',{1:'누른 날짜 줄에서 커지며 올라옴'});
row3(mv,'달 넘기기',{1:'목록을 위아래로 넘기면 작은 달력의 표시가 따라오고, 달이 바뀌면 달력도 바뀜'});
row3(mv,'월 · 주 · 일 전환',{1:'보고 있던 날짜가 제자리에 남고 작은 달력이 접힘'});
row3(mv,'일정 끌기',{1:'들면 1.04배와 그림자, 놓을 날짜 줄이나 작은 달력 칸에 테두리'});
row3(mv,'위쪽 화면 접기',{1:'목록을 올리면 그림이 접히고 작은 달력은 한 주만 남음'});
row3(RV,'강조색',{2:'흰색과 검정을 쓰고, 오늘과 어두운 화면의 강조에만 노랑을 써요'});
row3(RV,'색만으로 구분하지 않기',{2:'완료는 체크와 취소선, 작은 달력에서는 빈 점'});
row3(RV,'여러 날 일정',{2:'작은 달력 아래 한 줄로 모으고, 하루 화면에서 진행 정도를 보여 줌'});
