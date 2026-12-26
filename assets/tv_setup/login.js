(() => {
  'use strict';
  const byId = id => document.getElementById(id);
  const state = byId('state'), submit = byId('submit'), password = byId('password');
  const form = document.querySelector('form');
  const fragment = location.hash.slice(1);
  history.replaceState(null, '', '/');
  let key;

  async function send(data) {
    const nonce = nacl.randomBytes(24);
    const bytes = new TextEncoder().encode(JSON.stringify(data));
    const box = nacl.secretbox(bytes, nonce, key);
    const payload = new Uint8Array(nonce.length + box.length);
    payload.set(nonce);
    payload.set(box, nonce.length);
    const response = await fetch('/setup', {
      method:'POST', credentials:'omit', redirect:'error',
      headers:{'Content-Type':'application/octet-stream'}, body:payload
    });
    if (!response.ok) throw new Error();
    const reply = new Uint8Array(await response.arrayBuffer());
    const opened = nacl.secretbox.open(reply.slice(24), reply.slice(0,24), key);
    if (!opened) throw new Error();
    const result = JSON.parse(new TextDecoder().decode(opened));
    if (result.request !== btoa(String.fromCharCode(...nonce))) throw new Error();
    return result;
  }

  function disconnected() {
    state.className = '';
    state.textContent = '未连接';
    password.value = '';
    submit.disabled = true;
    byId('error').textContent = '连接不可用，请查看电视提示并重新扫码。';
  }

  byId('toggle').onclick = e => {
    const show = password.type === 'password';
    password.type = show ? 'text' : 'password';
    e.currentTarget.textContent = show ? '隐藏' : '显示';
  };
  form.onsubmit = async event => {
    event.preventDefault();
    if (submit.disabled) return;
    submit.disabled = true;
    submit.textContent = '电视正在登录…';
    byId('error').textContent = '';
    try {
      const reply = await send({action:'login',site:byId('site').value.trim(),
        user:byId('user').value.trim(),password:password.value});
      password.value = '';
      if (reply.done) {
        key.fill(0);
        form.hidden = true;
        state.textContent = '已完成';
        byId('title').textContent = '电视已登录';
        byId('hint').textContent = '现在可以关闭此页，回到电视继续观看。';
      } else {
        byId('error').textContent = reply.error;
        submit.disabled = false;
        submit.textContent = '重新登录';
      }
    } catch {
      disconnected();
      submit.textContent = '连接已断开';
    }
  };
  (async () => {
    try {
      key = Uint8Array.from(atob(fragment.replace(/-/g,'+').replace(/_/g,'/')), c=>c.charCodeAt(0));
      const info = await send({action:'hello'});
      byId('site').value = info.site;
      state.textContent = '已连接电视';
      state.className = 'ready';
      submit.disabled = false;
    } catch { disconnected(); }
  })();
})();
