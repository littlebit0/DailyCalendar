'use strict';
const $ = (id) => document.getElementById(id);
const won = (n) => `${n.toLocaleString('ko-KR')}원`;
const day = (iso) => new Date(iso).toLocaleDateString('ko-KR', { timeZone: 'Asia/Seoul', year: 'numeric', month: 'long', day: 'numeric' });
const MONTHLY = 'daily_premium_monthly';
const PLAN = { monthly: '월간 구독', yearly: '연간 이용권', semester: '학기권' };
const ERRORS = {
  invalid_phone: '휴대전화 번호를 다시 확인해 주세요.',
  already_active: '이미 쓰고 있는 이용권이 있어요.',
  payment_in_progress: '앞선 결제를 확인하고 있어요. 잠시 뒤 페이지를 새로 고쳐 주세요.',
  not_for_sale: '지금은 살 수 없는 이용권이에요. 페이지를 새로 고쳐 주세요.',
  payment_unavailable: '결제 회사에 연결하지 못했어요. 잠시 뒤 다시 시도해 주세요.',
};
let shop;
// 결제창에 다녀와도 로그인이 남도록 이 탭에만 둔다. 한 시간 뒤 만료된다.
let token = sessionStorage.getItem('token');

function say(text) {
  $('message').textContent = text;
  $('message').hidden = !text;
}

async function api(path, method = 'GET', body) {
  const res = await fetch(path, {
    method,
    headers: { ...(token && { authorization: `Bearer ${token}` }), ...(body && { 'content-type': 'application/json' }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  const json = await res.json().catch(() => ({}));
  if (res.ok) return json;
  if (res.status === 401) {
    token = null;
    sessionStorage.removeItem('token');
    show(null);
    throw new Error('다시 로그인해 주세요.');
  }
  throw new Error(ERRORS[json.error] ?? '처리하지 못했어요. 잠시 뒤 다시 시도해 주세요.');
}

/** 버튼을 잠그고 실행한다. 실패하면 이유를 보여 준다. */
async function run(button, work) {
  button.disabled = true;
  say('');
  try {
    await work();
  } catch (error) {
    say(error instanceof TypeError ? '네트워크 연결을 확인해 주세요.' : error.message);
  } finally {
    button.disabled = false;
  }
}

const planName = (id) => (id === MONTHLY ? PLAN.monthly : id === 'daily_premium_yearly' ? PLAN.yearly : `학기권 ${id.at(-1)}개월`);
const selected = () => shop.products.find((p) => p.productId === $('form').elements.plan?.value);

function showTerms() {
  const p = selected();
  if (!p) return;
  $('terms').textContent = p.productId === MONTHLY
    ? `오늘 ${won(p.price)}을 결제하고, 해지할 때까지 매달 자동으로 결제돼요. 해지는 이 페이지에서 할 수 있어요.`
    : `오늘 한 번만 ${won(p.price)}을 결제해요. ${day(p.endsAt)}까지 쓸 수 있고, 자동으로 갱신되지 않아요.`;
}

function show(plan) {
  $('login').hidden = Boolean(plan);
  $('current').hidden = !plan?.plan && !plan?.cancelable;
  $('shop').hidden = !plan || Boolean(plan.plan) || shop.products.length === 0;
  if (!plan) return;
  $('current-text').textContent = plan.plan ? `${PLAN[plan.plan]}을 쓰고 있어요.` : '이용권이 끝났지만 자동 결제가 남아 있어요.';
  $('current-sub').textContent = plan.nextPaymentAt
    ? `다음 결제일은 ${day(plan.nextPaymentAt)}이에요.`
    : plan.expiresAt ? `${day(plan.expiresAt)}까지 쓸 수 있어요.` : '';
  $('cancel-button').hidden = !plan.cancelable;
}

const refresh = async () => show(await api('/v1/web/plan'));

function plansList() {
  $('plans').replaceChildren(...shop.products.map((p, i) => {
    const label = document.createElement('label');
    label.className = 'plan';
    const input = Object.assign(document.createElement('input'), { type: 'radio', name: 'plan', value: p.productId, checked: i === 0 });
    const name = document.createElement('span');
    const note = document.createElement('small');
    note.textContent = p.productId === MONTHLY ? '매달 자동 결제' : '한 번만 결제';
    name.append(planName(p.productId), note);
    const price = document.createElement('strong');
    price.textContent = won(p.price);
    label.append(input, name, price);
    return label;
  }));
  showTerms();
}

$('plans').addEventListener('change', showTerms);
$('login-button').addEventListener('click', () => {
  if (!window.google?.accounts?.oauth2) return say('Google 로그인을 불러오지 못했어요. 페이지를 새로 고쳐 주세요.');
  google.accounts.oauth2.initTokenClient({
    client_id: shop.googleClientId,
    scope: 'openid',
    callback: (res) => {
      if (!res.access_token) return say('로그인하지 못했어요. 다시 시도해 주세요.');
      token = res.access_token;
      sessionStorage.setItem('token', token);
      void run($('login-button'), refresh);
    },
    error_callback: () => say('로그인 창이 닫혔어요. 다시 시도해 주세요.'),
  }).requestAccessToken();
});
$('form').addEventListener('submit', (event) => {
  event.preventDefault();
  void run($('buy-button'), async () => {
    const phone = $('phone').value.replace(/\D/g, '');
    if (!/^01\d{8,9}$/.test(phone)) {
      $('phone').focus();
      throw new Error(ERRORS.invalid_phone);
    }
    const { payUrl } = await api('/v1/web/checkout', 'POST', { productId: selected().productId, phone });
    location.assign(payUrl);
  });
});
$('cancel-button').addEventListener('click', () => {
  if (!confirm('자동 결제를 해지할까요? 이미 결제한 기간은 끝까지 쓸 수 있어요.')) return;
  void run($('cancel-button'), async () => {
    show(await api('/v1/web/cancel', 'POST'));
    say('자동 결제를 해지했어요.');
  });
});
// 결제창에서 뒤로 왔을 때도 지금 상태를 다시 읽는다.
window.addEventListener('pageshow', (event) => {
  if (event.persisted && token) void run($('buy-button'), refresh);
});

void run($('login-button'), async () => {
  shop = await api('/v1/web/products');
  $('support').textContent = shop.supportEmail;
  $('support').href = `mailto:${shop.supportEmail}`;
  plansList();
  if (token) await refresh();
  else show(null);
});
