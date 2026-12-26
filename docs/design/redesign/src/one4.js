// --- 문구 개선으로 더한 화면 (2026-12-26). 앱에는 있지만 처음 시안에 없던 상태들.
let toast=(t,a='')=>`<div class="abs fx" data-n="알림 띠" style="left:16px;right:16px;bottom:96px;min-height:52px;border-radius:18px;background:var(--ink);color:var(--bg);padding:10px 16px;font-size:15px;line-height:21px;font-weight:600;gap:12px;z-index:9"><span class="gr">${t}</span>${a?`<span style="font-weight:700">${a}</span>`:''}</div>`;
let lockP=(m,d)=>pg('개인정보 및 잠금','설정',grp('앱 잠금',[row('앱 잠금',{d,sw:1}),row('잠금 방식 변경',{v:m,go:1})])+grp('개인정보',[row('익명 사용성 분석 허용',{d:'일정 내용, 검색어, 계정 정보는 보내지 않아요.',sw:1}),row('자동 오류 보고',{sw:1})]));
let note=(i,t,c='--warn')=>`<div class="card" style="margin-top:18px"><div class="rw" style="gap:12px;padding:14px"><span style="color:var(${c})">${ic(i)}</span><div class="gr" style="font-size:15px;line-height:22px">${t}</div></div></div>`;
let fail=(x)=>`<div class="gb"></div>`+R.find(r=>r.n==='로그인'&&r.g==='시작·잠금').f().replace(/<div class="abs" style="left:24px;right:24px;bottom:44px/,`<div class="abs fx" data-n="오류 안내" style="left:24px;right:24px;top:300px;gap:12px;background:var(--surf);border-radius:20px;padding:16px;align-items:flex-start"><span style="color:var(--warn)">${ic('error')}</span><span class="gr" style="font-size:15px;line-height:22px">${x}</span></div>$&`);
// 캘린더
add1('캘린더','음성 처리 중',()=>mOff()+sh(400,`<div style="text-align:center;padding-top:22px"><div class="mt" style="font-size:15px">처리하고 있어요…</div><div style="font-size:24px;font-weight:700;line-height:34px;margin:18px 10px">내일 오전 9시에<br>헬스장 일정 추가해줘</div><div class="fx" style="justify-content:center;gap:10px;height:60px">${[1,.6,.3].map(o=>`<i style="width:12px;height:12px;border-radius:6px;background:var(--acc);opacity:${o}"></i>`).join('')}</div></div><div style="height:26px"></div>${btn('취소','g')}`));
add1('캘린더','저장됨 · 동기화 늦음',()=>mOff()+nav1()+toast('일정은 저장했어요. 다른 기기에는 조금 뒤에 반영돼요.')+home());
add1('캘린더','템플릿 추가 못함',()=>mOff()+nav1()+toast('이 날짜에는 없는 시각이라 추가하지 못했어요. 시간을 직접 정해 주세요.')+home());
// 일정
let alarmS=(rep,d)=>()=>`<div class="gb"></div>${status()}<div class="abs" style="left:16px;right:16px;top:58px">${shT('일정 추가')}<div class="card" style="padding:14px"><div class="mt">제목</div><div style="font-size:22px;font-weight:700;margin-top:2px">헬스장</div></div>`+grp('',[row('시작',{v:'12월 25일 (금) 09:00',go:1}),row('종료',{v:'12월 25일 (금) 10:00',go:1})])+grp('',[row('알림',{v:'시작할 때',i:'notifications',go:1}),row('일정 알람',{i:'alarm',d,sw:rep?0:1}),row('반복',{v:rep?'매주':'반복 없음',i:'repeat',go:1})])+`</div>`+home();
add1('일정','알람 · 반복 일정',alarmS(1,'반복 일정에는 아직 알람을 쓸 수 없어요.'));
add1('일정','알람 · Mac',alarmS(0,'시작할 때 소리로 알려요. 나중에 다시 울리게 할 수도 있어요.'));
// 시간표
add1('시간표','강의 필터',()=>bar1('학교 시간표에서 선택','x')+sh(660,`<div class="fx" style="height:44px"><b class="gr" style="font-size:22px">강의 필터</b><span style="color:var(--accT);font-size:17px;font-weight:600">완료</span></div><div style="margin:10px 0 4px"><span class="cp on">전체 학과 ${ic('close',16)}</span></div>${sec('단과대·학과 선택').replace('10px','14px')}<div class="fx" style="min-height:64px;border-top:1px solid var(--line)"><div class="gr"><div class="tt">공과대학</div><div class="mt">학과 6개</div></div>${ic('keyboard_arrow_down')}</div><div class="fx" style="min-height:64px;border-top:1px solid var(--line)"><div class="gr"><div class="tt">그 밖의 학과</div><div class="mt">단과대 정보가 없어 학과 이름으로 묶었어요</div></div>${ic('keyboard_arrow_down')}</div><div style="border-top:1px solid var(--line)"></div>${sec('이수구분').replace('10px','18px')}<div style="display:flex;flex-wrap:wrap;gap:10px 8px;padding-top:8px">${['전체','전공필수','전공선택','전공심화','부전공선택','자격과목','교양','교직'].map((x,i)=>`<span class="cp ${i?'':'on'}">${x}</span>`).join('')}</div>`));
add1('시간표','시간표 모두 지우기 확인',()=>R.find(r=>r.n==='시간표 설정').f().replace(home(),'')+dlg('시간표 모두 지우기','이번 학기 수업을 모두 지울까요? 휴강과 수업 방식 변경도 함께 지워져요.',['<div class="btn r hol">삭제</div>',btn('취소','n')])+home());
add1('시간표','시간표 저장 중',()=>R.find(r=>r.n==='시간표 설정').f().replace('Google Drive에 저장됨','Google Drive에 저장하고 있어요.').replace('수업 5개 · 방금 전','수업 5개'));
// 설정
add1('설정','앱 잠금 · 기기 잠금',()=>lockP('기기 잠금','앱을 열 때 기기 잠금으로 확인해요.'));
add1('설정','앱 잠금 · 화면만 가리기',()=>lockP('화면만 가리기','다른 앱으로 나가면 화면을 가려요.'));
add1('설정','잠금 방식 변경 확인',()=>lockP('화면만 가리기','다른 앱으로 나가면 화면을 가려요.').replace(home(),'')+dlg('잠금 방식 변경','잠금 방식을 바꿀까요?',[btn('계속'),btn('취소','n')])+home());
add1('설정','D-day 알림 직접 입력',()=>R.find(r=>r.g==='설정'&&r.n==='알림').f().replace(home(),'')+`<div class="scrim"></div><div class="up2" style="left:36px;right:36px;top:250px;background:var(--surf);border-radius:28px;padding:24px 20px 18px"><div style="font-size:20px;font-weight:700;margin-bottom:14px">D-day 알림 직접 입력</div>${fld('며칠 전에 알릴까요? 예: 7','7')}<div style="height:18px"></div>${btn('저장')}<div style="height:8px"></div>${btn('취소','n')}</div>`+home());
let gOff=(x)=>pg('계정','설정',(x||'')+grp('Google',[row('Google Drive',{i:'sync',d:'백업에 필요한 Google Drive 권한도 함께 요청해요.'}),row('Google로 계속',{lnk:1})])+grp('이 기기',[row('이 기기 데이터 모두 지우기',{red:1,d:'이 기기의 모든 일정과 설정을 삭제하고 시작 화면으로 돌아가요.'})]));
add1('설정','계정 · Google 연결 전',()=>gOff());
add1('설정','계정 · Google 연결 실패',()=>gOff(note('error','Google Drive에 연결하지 못했어요. 다시 시도해 주세요.')));
add1('설정','계정 · Google 연결 끊김',()=>pg('계정','설정',note('cloud_off','Google Drive 연결이 끊겼어요. 다시 연결해 주세요.')+grp('Google',[row('Google Drive',{i:'sync',d:'Google 연결이 끊겼어요. 다시 연결하면 동기화가 이어져요.'}),row('Google 다시 연결',{lnk:1})],'마지막 동기화 09:36')));
add1('설정','계정 · 동기화 중',()=>pg('계정','설정',grp('Google',[row('Google Drive 연결됨',{i:'sync',d:'마지막 동기화 09:36<br>다른 기기에서 바뀐 내용을 확인하고 있어요'}),row('지금 동기화',{lnk:1}),row('Google Drive에서 복원',{lnk:1})])));
let acc=()=>R.find(r=>r.n==='계정 및 동기화').f().replace(home(),'');
add1('설정','Google Drive에서 복원 확인',()=>acc()+dlg('Google Drive에서 복원','Google Drive 백업의 일정과 설정을 이 기기로 가져올까요? 아직 백업하지 않은 변경은 그대로 남아요.',[btn('복원'),btn('취소','n')])+home());
add1('설정','Apple 연결 끊기 확인',()=>acc()+dlg('Apple 연동 해지','Apple 계정 연결을 끊을까요? 이 기기의 일정은 그대로예요.',['<div class="btn r hol">연동 해지</div>',btn('취소','n')])+home());
add1('설정','Daily 계정 탈퇴 확인',()=>acc()+dlg('Daily 계정 탈퇴','연결된 계정, Google Drive 백업, 이 기기의 일정과 설정이 모두 지워져요. 되돌릴 수 없어요.',['<div class="btn r hol">Daily 계정 탈퇴</div>',btn('취소','n')])+home());
add1('설정','분류 삭제',()=>R.find(r=>r.g==='설정'&&r.n==='분류').f().replace(home(),'')+dlg('분류 삭제','"모임" 분류에 일정 12개가 있어요. 일정을 어떻게 할까요?',[fld('옮길 분류','기본'),'<div style="font-size:15px;line-height:22px;color:var(--sub);padding:2px 2px 8px">LMS 일정 2개는 지울 수 없어서 선택한 분류로 옮겨요.</div>',btn('다른 분류로 옮기기'),'<div class="btn r hol">일정도 모두 삭제</div>',btn('취소','n')])+home());
add1('설정','캘린더 가져오기 결과',()=>R.find(r=>r.n==='캘린더 데이터 옮기기').f().replace(home(),'')+dlg('가져오기를 마쳤어요.','일정 38개를 추가했어요.<br>일정 2개는 반복을 가져오지 못해 한 번만 추가했어요.',[btn('확인')])+home());
add1('설정','Siri 답변',()=>`<div class="gb"></div>${status()}<div class="abs" style="left:16px;right:16px;top:70px"><div style="font-size:22px;font-weight:700;margin-bottom:16px">Siri 답변</div>${[['12월 25일, 오늘 일정 알려줘','오늘은 성탄절, 공휴일이에요.'],['12월 17일, 오늘 일정 알려줘','오늘은 일정이 없어요.']].map(([q,a])=>`<div class="mt" style="margin:18px 4px 8px">${q}</div><div class="fx" style="background:var(--surf);border-radius:24px;padding:18px;gap:14px"><span class="ib" style="width:44px;height:44px;border-radius:22px">${ic('graphic_eq')}</span><span class="gr" style="font-size:20px;line-height:28px;font-weight:600">${a}</span></div>`).join('')}</div>`+home());
// 학사
let lmsE=(t,x)=>()=>pg('학교 LMS 연결','학사 관리',`<div style="height:18px"></div><div class="card" style="padding:18px"><div class="fx" style="gap:10px;color:var(--warn)">${ic('error')}<b style="font-size:17px;color:var(--ink)">${t}</b></div><div class="tx" style="font-size:15px;line-height:22px;margin:8px 0 16px">${x[0]}</div>${btn(x[1])}${x[2]?`<div style="height:8px"></div>${btn(x[2],'g')}`:''}</div>`);
add1('학사','LMS 로그인 풀림',lmsE('학교 로그인이 풀렸어요.',['다시 로그인해 주세요.','학교 계정으로 로그인','저장된 정보로 다시 로그인']));
add1('학사','LMS 로그인 확인 못함',lmsE('로그인을 확인하지 못했어요.',['학교 로그인이 완료됐는지 확인하지 못했어요. 학교 계정으로 다시 로그인해 주세요.','학교 계정으로 로그인']));
add1('학사','LMS 학교 정보 다름',lmsE('학교 정보가 맞지 않아요.',['학교를 다시 선택해 주세요.','학교 다시 선택']));
// 시작·잠금
add1('시작·잠금','Apple 로그인 실패',()=>fail('Apple로 로그인하지 못했어요. 잠시 후 다시 시도하거나 Google로 계속해 주세요.'));
add1('시작·잠금','Apple 로그인 중단',()=>fail('Apple 로그인을 마치지 못했어요. 다시 시도해 주세요.'));
add1('시작·잠금','PIN이 더 길 때',()=>pin('잠겨 있어요.','PIN이 더 길면 이어서 입력하고,<br>틀렸으면 지우고 다시 입력해 주세요.',4));
add1('시작·잠금','일정 형식 업데이트',()=>mid('sync','업데이트하고 있어요','일정을 새 버전에 맞게 바꾸고 있어요.','',1));
