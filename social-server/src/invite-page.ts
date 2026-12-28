import { createHash } from 'node:crypto';

const APP_STORE = 'https://apps.apple.com/app/id6784087335';
const PLAY_STORE = 'https://play.google.com/store/apps/details?id=com.littlebit0.dailycalendar';

const style = `
:root{color-scheme:light dark}
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;font:16px/1.6 system-ui,sans-serif;background:Canvas;color:CanvasText}
main{max-width:22rem;padding:2rem;text-align:center}
h1{font-size:1.4rem;margin:0 0 .5rem}
a{display:block;margin-top:.75rem;padding:.8rem;border-radius:1rem;text-decoration:none;color:inherit;border:1px solid GrayText}
#open{background:CanvasText;color:Canvas;font-weight:600}
`;

// 초대 값은 # 뒤에 있어 서버와 접속 기록에 오지 않는다. 이 화면만 읽어 앱에 넘긴다.
const script = `
var text = {
  ko: ['Daily 친구 초대', 'Daily가 열리면 바로 친구가 돼요.', 'Daily에서 열기', '초대 링크가 완전하지 않아요. 링크를 다시 받아 주세요.', 'Daily가 없다면 설치한 뒤 이 링크를 다시 눌러 주세요.'],
  en: ['Daily friend invitation', 'You become friends as soon as Daily opens.', 'Open in Daily', 'This invitation link is incomplete. Ask for a new one.', 'No Daily yet? Install it, then tap this link again.'],
  ja: ['Dailyの友だち招待', 'Dailyが開くとすぐに友だちになります。', 'Dailyで開く', '招待リンクが不完全です。もう一度送ってもらってください。', 'Dailyがない場合は、インストール後にこのリンクをもう一度タップしてください。'],
  zh: ['Daily 好友邀請', '開啟 Daily 後就會立即成為好友。', '在 Daily 中開啟', '邀請連結不完整，請對方重新傳送。', '還沒有 Daily？安裝後再點一次這個連結。']
};
// 이 화면이 열려 있을 때 다른 초대를 누르면 # 뒤만 바뀌고 화면은 다시 열리지 않는다.
onhashchange = function () { location.reload(); };
var lang = (navigator.language || 'ko').slice(0, 2);
var t = text[lang] || text.en;
var token = /^#([\\w-]{22})$/.exec(location.hash);
var open = document.getElementById('open');
document.documentElement.lang = text[lang] ? lang : 'en';
document.getElementById('title').textContent = t[0];
document.getElementById('text').textContent = token ? t[1] : t[3];
document.getElementById('install').textContent = t[4];
open.textContent = t[2];
if (token) {
  open.href = 'dailycalendar://invite/' + token[1];
  location.href = open.href;
} else {
  open.remove();
}
`;

const hash = (value: string) => `'sha256-${createHash('sha256').update(value).digest('base64')}'`;
export const invitePageCsp = `default-src 'none'; script-src ${hash(script)}; style-src ${hash(style)}; base-uri 'none'; frame-ancestors 'none'`;

/** 초대 링크를 브라우저로 연 사람에게 보인다. 앱을 바로 열고, 앱이 없으면 설치를 안내한다. */
export const invitePage = `<!doctype html>
<html lang="ko">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex">
<meta property="og:title" content="Daily 친구 초대">
<meta property="og:description" content="누르면 Daily가 열리고 바로 친구가 돼요.">
<title>Daily</title>
<style>${style}</style>
</head>
<body>
<main>
<h1 id="title">Daily 친구 초대</h1>
<p id="text"></p>
<a id="open" href="#">Daily</a>
<p id="install"></p>
<a href="${APP_STORE}">App Store</a>
<a href="${PLAY_STORE}">Google Play</a>
</main>
<script>${script}</script>
</body>
</html>
`;
