// ARMAGEDON - interface. Conversa so com o motor local (Armagedon.ps1).
'use strict';
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const TOKEN = location.hash.slice(1);
const DEMO = TOKEN === 'demo' || location.protocol === 'file:';

const TITULOS = {
  inicio: ['Ferramentas', 'Escolha o que vamos fazer agora'],
  central: ['Central', 'Visão geral do notebook ligado pelo cabo'],
  instalacao: ['Instalação ao vivo', 'O log do modo automático, linha a linha'],
  verificacao: ['Verificação', 'AnyDesk, LedVision, LED Tool, logon e programas'],
  acoes: ['Ações', 'Comandos enviados ao notebook'],
  configuracoes: ['Configurações', 'Uma configuração para todas as máquinas e o pendrive pronto'],
  simulador: ['Simulador de painel', 'Quantos gabinetes, qual processadora, quanto consome'],
  projeto: ['Projeto livre', 'Monte a parede e veja receivings, fontes e cabos no lugar'],
  catalogo: ['Catálogo', 'Gabinete e processadoras usados pelo simulador'],
  ajustes: ['Ajustes', 'Este PC, senha de teste e kit'],
};
const ICONES = {
  ok: '<svg viewBox="0 0 24 24"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>',
  erro: '<svg viewBox="0 0 24 24"><path d="M6 6l12 12M18 6L6 18"/></svg>',
  info: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.5"/></svg>',
  feito: '<svg viewBox="0 0 24 24"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>',
};
const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

// ---------------- Navegacao com transicao ----------------
let abaAtual = 'inicio';
const NOMES_FERR = { notebooks: 'Configurar notebooks', simulador: 'Simulador de painel' };
function mostrarFerramenta(aba) {
  const b = $(`#nav button[data-aba="${aba}"]`), ferr = b?.dataset.ferr || '';
  $$('#nav button[data-ferr]').forEach(x => x.hidden = x.dataset.ferr !== ferr);
  $('#nav-grupo').textContent = NOMES_FERR[ferr] || ''; $('#nav-grupo').hidden = !ferr;
  $('#pilula').hidden = ferr !== 'notebooks';
}
function irPara(aba) {
  if (aba === abaAtual) return;
  const ordem = Object.keys(TITULOS);
  const paraFrente = ordem.indexOf(aba) > ordem.indexOf(abaAtual);
  const velha = $(`.pagina[data-pagina="${abaAtual}"]`), nova = $(`.pagina[data-pagina="${aba}"]`);
  nova.style.transition = 'none';
  nova.classList.toggle('sai-esq', !paraFrente);
  void nova.offsetWidth; nova.style.transition = '';
  velha.classList.toggle('sai-esq', paraFrente);
  velha.classList.remove('ativa'); nova.classList.add('ativa'); nova.classList.remove('sai-esq');
  $$('#nav button').forEach(b => b.classList.toggle('ativo', b.dataset.aba === aba));
  mostrarFerramenta(aba); moverIndicador();
  const topo = $('.topo'); topo.classList.add('troca');
  setTimeout(() => { $('#titulo').textContent = TITULOS[aba][0]; $('#subtitulo').textContent = TITULOS[aba][1]; topo.classList.remove('troca'); }, 220);
  abaAtual = aba;
  if (aba === 'configuracoes') carregarConfig();
  if (aba === 'simulador' || aba === 'catalogo') window.Simulador?.abrir(aba);
  if (aba === 'projeto') window.Projeto?.abrir();
  if (aba === 'instalacao') { naoLidas = 0; badge('#badge-log', 0); if ($('#auto-rolar').checked) rolarFim(); }
}
function moverIndicador() {
  const b = $('#nav button.ativo'); if (!b) return;
  const ind = $('.nav-indicador');
  ind.style.transform = `translateY(${b.offsetTop}px)`; ind.style.height = b.offsetHeight + 'px';
}
$$('#nav button').forEach(b => b.addEventListener('click', () => irPara(b.dataset.aba)));
$$('.ferr[data-abre]').forEach(b => b.addEventListener('click', () => irPara(b.dataset.abre)));
mostrarFerramenta('inicio');
window.addEventListener('resize', moverIndicador);
document.addEventListener('keydown', e => {
  const vis = $$('#nav button').filter(b => !b.hidden);
  if (e.ctrlKey && e.key >= '1' && e.key <= '9' && vis[+e.key - 1]) { irPara(vis[+e.key - 1].dataset.aba); e.preventDefault(); }
  if (e.key === 'Escape' && !document.querySelector('.modal.aberto') && abaAtual !== 'inicio') irPara('inicio');
});

function badge(sel, n) { const b = $(sel); b.textContent = n > 99 ? '99+' : n; b.classList.toggle('mostra', n > 0); }

// ---------------- Conversa com o motor ----------------
async function api(caminho, corpo) {
  if (DEMO) return demoApi(caminho, corpo);
  const r = await fetch(caminho, {
    method: corpo ? 'POST' : 'GET', headers: { 'X-Armagedon': TOKEN, 'Content-Type': 'application/json' },
    body: corpo ? JSON.stringify(corpo) : undefined, cache: 'no-store',
  });
  return r.json();
}

async function acao(nome, extra = {}, botao) {
  if (botao) botao.disabled = true;
  try {
    const r = await api('/api/acao', { acao: nome, ...extra });
    if (r.msg) toast(r.msg, r.ok ? 'info' : 'warn');
    return r;
  } catch { toast('O motor do Armagedon não respondeu.', 'erro'); }
  finally { if (botao) setTimeout(() => (botao.disabled = false), 600); }
}
$$('[data-acao]').forEach(b => b.addEventListener('click', () => acao(b.dataset.acao, {}, b)));

// ---------------- Toasts, atividade, modal ----------------
function toast(texto, nivel = 'info') {
  const t = document.createElement('div');
  t.className = `toast ${nivel}`; t.innerHTML = `<i class="ponto ${nivel === 'info' ? 'warn' : nivel}" style="${nivel === 'info' ? 'background:var(--laranja)' : ''}"></i><span>${esc(texto)}</span>`;
  $('#toasts').append(t);
  setTimeout(() => { t.classList.add('sai'); setTimeout(() => t.remove(), 400); }, nivel === 'erro' ? 7000 : 4200);
  while ($('#toasts').children.length > 4) $('#toasts').firstChild.remove();
}
function addAtividade(a) {
  const ul = $('#atividade'); $('.vazio', ul)?.remove();
  const li = document.createElement('li');
  li.innerHTML = `<time>${esc(a.hora)}</time><i class="ponto ${a.nivel === 'info' ? 'info' : a.nivel}"></i><span>${esc(a.texto)}</span>`;
  ul.prepend(li);
  while (ul.children.length > 80) ul.lastChild.remove();
}
$('#limpar-atividade').addEventListener('click', () => { $('#atividade').innerHTML = '<li class="vazio">Nada por enquanto.</li>'; });
$('#atividade').innerHTML = '<li class="vazio">Nada por enquanto.</li>';

function confirmar(titulo, texto, rotulo = 'Confirmar') {
  return new Promise(ok => {
    $('#modal-titulo').textContent = titulo; $('#modal-texto').textContent = texto; $('#modal-sim').textContent = rotulo;
    const m = $('#modal'); m.classList.add('aberto');
    const fim = v => { m.classList.remove('aberto'); $('#modal-sim').onclick = $('#modal-nao').onclick = null; ok(v); };
    $('#modal-sim').onclick = () => fim(true); $('#modal-nao').onclick = () => fim(false);
  });
}

// ---------------- Acoes com escolha ----------------
let programa = 'LedVision', destino = 'c';
$$('#programas .chip').forEach(c => c.addEventListener('click', () => {
  $$('#programas .chip').forEach(x => x.classList.remove('ativo')); c.classList.add('ativo'); programa = c.textContent;
}));
$$('#destino button').forEach(b => b.addEventListener('click', () => {
  $$('#destino button').forEach(x => x.classList.remove('ativo')); b.classList.add('ativo'); destino = b.dataset.d;
}));
$('#btn-abrir').addEventListener('click', e => acao('abrir', { programa }, e.currentTarget));
$('#btn-kit').addEventListener('click', e => acao('enviarKit', { destino }, e.currentTarget));
$('#btn-arquivos').addEventListener('click', e => acao('enviarArquivos', { destino }, e.currentTarget));
$('#btn-reiniciar').addEventListener('click', async e => {
  if (await confirmar('Reiniciar o notebook?', 'Ele reinicia em 5 segundos. A conexão cai até o Windows voltar.', 'Reiniciar')) acao('reiniciar', {}, e.target);
});
$('#btn-rede').addEventListener('click', async e => {
  if (await confirmar('Desligar a rede de teste?', 'Tira a senha temporária, o IP fixo e o acesso remoto do notebook. Depois disso o Armagedon só volta a enxergá-lo se o TESTE-REDE for rodado nele de novo.', 'Desligar')) acao('desligarRede', {}, e.target);
});

// ---------------- Configuracoes ----------------
const form = $('#form-cfg');
let cfgAtual = null, pendriveSel = '', modoPendrive = 'oficial';
async function carregarConfig() {
  const r = await api('/api/acao', { acao: 'lerConfig' });
  const c = r?.config; cfgAtual = c; if (!c) return;
  for (const i of form.querySelectorAll('input')) {
    i.classList.remove('mudou');
    if (i.type === 'password') { i.value = ''; i.placeholder = c[i.dataset.senha] ? '•••••••• definida (vazio = manter)' : 'não definida'; }
    else if (i.name === 'hora') i.value = c.hora || '00:30';
    else i.value = c[i.name] || '';
  }
  exemploNome();
  const falta = c.existe ? [!c.wifiNome && 'Wi-Fi', !c.anydeskDefinida && 'AnyDesk'].filter(Boolean) : ['pasta'];
  $('#cfg-tag').textContent = !c.existe ? 'sem pasta' : falta.length ? 'falta ' + falta.join(' e ') : 'completa';
  $('#cfg-tag').className = 'tag ' + (falta.length ? 'warn' : 'ok');
  badge('#badge-cfg', falta.length ? 1 : 0);
  const progs = c.programas || [], ok = progs.filter(p => p.arquivo).length;
  $('#inst-tag').textContent = `${ok} de ${progs.length}`; $('#inst-tag').className = 'tag ' + (ok === progs.length && ok ? 'ok' : 'warn');
  $('#lista-inst').innerHTML = progs.map(p => `<li><i class="ponto ${p.arquivo ? 'ok' : 'erro'}"></i>${esc(p.nome)}<small>${p.arquivo ? esc(p.arquivo) + ' · ' + p.mb + ' MB · ' + esc(p.origem) + ' · ' + esc(p.data) : 'não encontrei (coloque em Downloads)'}</small></li>`).join('');
}
function exemploNome() {
  const p = form.prefixo.value.trim().toUpperCase();
  $('#cfg-exemplo').textContent = p ? `ex.: ${(p + 'PE0G44PH').slice(0, 15)}` : 'sem prefixo: o nome do Windows não muda';
}
form.prefixo.addEventListener('input', exemploNome);
form.addEventListener('input', e => e.target.classList.add('mudou'));
form.addEventListener('submit', async e => {
  e.preventDefault();
  const d = Object.fromEntries(new FormData(form));
  const r = await acao('salvarConfig', d, $('#btn-salvar-cfg'));
  for (const i of form.querySelectorAll('input[type=password]')) i.value = '';
  if (r?.ok) carregarConfig();
});
$('#btn-recarregar-cfg').addEventListener('click', carregarConfig);
$('#btn-procurar-inst').addEventListener('click', carregarConfig);
$$('#modo-pendrive button').forEach(b => b.addEventListener('click', () => {
  $$('#modo-pendrive button').forEach(x => x.classList.remove('ativo')); b.classList.add('ativo'); modoPendrive = b.dataset.m;
  $('#modo-nota').textContent = modoPendrive === 'teste'
    ? 'Teste: inclui o TESTE-REDE e a senha de teste, para o Armagedon acompanhar pelo cabo. Não use em máquina de cliente.'
    : 'Oficial: sem nada de teste. Se o pendrive já foi de teste, os arquivos de teste são removidos.';
}));
let pendHash = '';
function desenharPendrives(lista, montando) {
  if (!lista.some(p => p.unidade === pendriveSel)) pendriveSel = lista[0]?.unidade || '';
  const h = JSON.stringify([lista, pendriveSel]);
  $('#btn-montar').classList.toggle('girando', montando); $('#btn-montar').disabled = montando || !pendriveSel;
  if (h === pendHash) return; pendHash = h;
  const ico = '<svg viewBox="0 0 24 24"><rect x="7" y="2" width="10" height="8" rx="1"/><rect x="5" y="10" width="14" height="12" rx="2"/></svg>';
  const tag = m => m === 'teste' ? '<span class="tag warn">TESTE</span>' : m === 'oficial' || m === 'kit' ? '<span class="tag ok">kit</span>' : '<span class="tag">vazio</span>';
  $('#pendrives').innerHTML = lista.length ? lista.map(p => `<button class="pendrive ${p.unidade === pendriveSel ? 'ativo' : ''}" data-u="${esc(p.unidade)}">${ico}<div><b>${esc(p.unidade)} ${esc(p.nome || 'Pendrive')}</b><small>${p.livreGb} GB livres de ${p.totalGb} GB</small></div>${tag(p.modo)}</button>`).join('')
    : '<p class="nota">Nenhum pendrive plugado neste PC.</p>';
  $$('#pendrives .pendrive').forEach(b => b.addEventListener('click', () => { pendriveSel = b.dataset.u; pendHash = ''; desenharPendrives(lista, montando); }));
}
$('#btn-montar').addEventListener('click', async e => {
  const p = (ultimoEstado?.pendrives || []).find(x => x.unidade === pendriveSel); if (!p) return;
  const teste = modoPendrive === 'teste';
  if (await confirmar(`Montar o pendrive ${p.unidade} ${p.nome || ''}?`,
    `Vai gravar o kit, os instaladores e a configuração como pendrive ${teste ? 'de TESTE (com a senha de teste)' : 'OFICIAL'}. Arquivos com o mesmo nome são substituídos; o resto do pendrive fica como está.`, 'Montar'))
    acao('montarPendrive', { unidade: p.unidade, modo: modoPendrive }, e.currentTarget);
});
$('#btn-enviar-cfg').addEventListener('click', async e => {
  if (await confirmar('Enviar a configuração ao notebook?', `Copia o config-local.json (tem senhas) para ${destino === 'pendrive' ? 'o pendrive plugado no notebook' : 'C:\\ConfiguradorLED'} do notebook conectado. O destino é o escolhido na aba Ações.`, 'Enviar'))
    acao('enviarConfig', { destino }, e.target);
});

// ---------------- Maquinas na rede ----------------
let maqHash = '';
function desenharMaquinas(e) {
  const d = e.dhcp || {};
  $('#dhcp-tag').textContent = d.ativo ? 'IPs automáticos ligados' : d.erro ? 'IPs automáticos com erro' : 'IPs automáticos desligados';
  $('#dhcp-tag').className = 'tag ' + (d.ativo ? 'ok' : 'warn'); $('#dhcp-tag').title = d.erro || '';
  const lista = e.maquinas || [];
  const h = JSON.stringify([lista, e.alvo, d.ativo]); if (h === maqHash) return; maqHash = h;
  const ico = '<svg viewBox="0 0 64 64"><rect x="12" y="14" width="40" height="26" rx="3"/><path d="M6 46h52l-4 5H10z"/></svg>';
  $('#maquinas').innerHTML = lista.length ? lista.map((m, k) => `<button class="maquina ${m.online ? '' : 'off'} ${m.ip === e.alvo ? 'ativo' : ''}" data-ip="${esc(m.ip)}" style="animation-delay:${k * 40}ms">${ico}<div><b>${esc(m.nome || 'Notebook')}</b><small>${esc(m.ip)}${m.online ? '' : ' · desligado'}</small></div><i class="ponto"></i></button>`).join('')
    : `<p class="nota">${d.ativo ? 'Nenhuma máquina ainda. Ligue o cabo no notebook: ele recebe o IP sozinho e aparece aqui.' : 'Configure este PC (aba Ajustes) para ligar os IPs automáticos da rede do cabo.'}</p>`;
  $$('#maquinas .maquina').forEach(b => b.addEventListener('click', () => acao('selecionar', { ip: b.dataset.ip })));
}

// ---------------- Linha do tempo das etapas ----------------
const ETAPAS = [['Preparar', 'Wi-Fi e agenda'], ['Configurar', 'Instala tudo'], ['Final', 'Confere e fecha']];
function estadoEtapas(et, conectado) {
  const rod = et?.Rodando || '', ag = et?.Agendada || '';
  const ultima = (et?.Arquivo || '').match(/^auto-(\w+)-/)?.[1] || '';
  const idx = n => ETAPAS.findIndex(e => e[0] === n);
  let estados = ETAPAS.map(() => ''), nota = 'Nenhum log do modo automático ainda.', tag = ['—', ''];
  if (!conectado) return { estados, nota: 'Notebook não conectado.', tag: ['offline', ''] };
  if (rod) {
    const i = idx(rod); estados = ETAPAS.map((_, k) => k < i ? 'feito' : k === i ? 'ativo' : '');
    nota = `A etapa ${rod} está rodando agora.`; tag = ['em andamento', 'laranja'];
  } else if (ag) {
    const i = idx(ag); estados = ETAPAS.map((_, k) => k < i ? 'feito' : k === i ? 'espera' : '');
    nota = `A etapa ${ag} começa no próximo logon do notebook.`; tag = ['aguardando logon', 'warn'];
  } else if (ultima) {
    const i = idx(ultima); estados = ETAPAS.map((_, k) => k <= i ? 'feito' : '');
    nota = ultima === 'Final' ? 'Modo automático concluído. Confira a aba Verificação.' : `Última etapa executada: ${ultima}. Nada agendado.`;
    tag = ultima === 'Final' ? ['concluído', 'ok'] : ['parado', 'warn'];
  }
  return { estados, nota, tag };
}
function desenharEtapas(sel, est) {
  const el = $(sel);
  const html = ETAPAS.map(([n, d], i) => {
    const s = est.estados[i];
    const dentro = s === 'feito' ? ICONES.feito : i + 1;
    return `<div class="passo ${s}"><div class="bolinha">${dentro}</div><b>${n}</b><small>${s === 'ativo' ? 'rodando agora' : s === 'espera' ? 'no próximo logon' : d}</small></div>`;
  }).join('');
  if (el.dataset.h !== html) { el.innerHTML = html; el.dataset.h = html; }
}

// ---------------- Log ----------------
let logFim = 0, logGer = -1, naoLidas = 0;
const contagem = { ok: 0, warn: 0, erro: 0 };
function nivel(l) {
  if (/\[OK\]/.test(l)) return 'ok';
  if (/\[ERRO\]|\[X\]/.test(l)) return 'erro';
  if (/\[!\]/.test(l)) return 'warn';
  if (/===/.test(l)) return 'title';
  return '';
}
function linhaHtml(l) {
  let h = esc(l).replace(/^(\d\d:\d\d:\d\d)/, '<span class="h">$1</span>');
  const q = $('#busca').value.trim();
  if (q) h = h.replace(new RegExp(q.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'gi'), m => `<mark>${m}</mark>`);
  return h;
}
function rolarFim() { const c = $('#log'); c.scrollTop = c.scrollHeight; }
function addLog(linhas, reinicio) {
  const c = $('#log');
  if (reinicio) { c.innerHTML = ''; contagem.ok = contagem.warn = contagem.erro = 0; }
  if (!linhas.length) return;
  $('.vazio', c)?.remove();
  const frag = document.createDocumentFragment();
  const q = $('#busca').value.trim().toLowerCase();
  for (const l of linhas) {
    const d = document.createElement('div'); const n = nivel(l);
    d.className = `l ${n} ${reinicio ? '' : 'nova'}`; d.dataset.t = l; d.innerHTML = linhaHtml(l);
    if (q && !l.toLowerCase().includes(q)) d.style.display = 'none';
    if (contagem[n] !== undefined) contagem[n]++;
    frag.append(d);
  }
  c.append(frag);
  while (c.children.length > 5000) c.firstChild.remove();
  $('#c-ok').textContent = contagem.ok; $('#c-warn').textContent = contagem.warn; $('#c-erro').textContent = contagem.erro;
  if ($('#auto-rolar').checked) rolarFim();
  if (abaAtual !== 'instalacao' && !reinicio) { naoLidas += linhas.length; badge('#badge-log', naoLidas); }
}
$$('#filtros button').forEach(b => b.addEventListener('click', () => {
  $$('#filtros button').forEach(x => x.classList.remove('ativo')); b.classList.add('ativo');
  $('#log').className = 'term-corpo' + (b.dataset.f === 'tudo' ? '' : ' f-' + b.dataset.f);
}));
$('#busca').addEventListener('input', () => {
  const q = $('#busca').value.trim().toLowerCase();
  $$('#log .l').forEach(d => { d.style.display = !q || d.dataset.t.toLowerCase().includes(q) ? '' : 'none'; d.innerHTML = linhaHtml(d.dataset.t); });
});
$('#log').addEventListener('wheel', e => { if (e.deltaY < 0) $('#auto-rolar').checked = false; });

// ---------------- Verificacao ----------------
let painelHash = '';
function desenharPainel(itens, conectado, ocupado, em) {
  const btn = $('#btn-verificar'); btn.classList.toggle('girando', ocupado);
  $('#ver-hora').textContent = !conectado ? 'Notebook não conectado: nada para verificar.' : ocupado ? 'Verificando… (o AnyDesk pode levar até 15 s)' : em ? `Última verificação às ${em}.` : 'Ainda não verificado.';
  const h = JSON.stringify([itens, ocupado && !itens.length, conectado]);
  if (h === painelHash) return; painelHash = h;
  const card = (i, k) => {
    const c = i.ok === true ? 'ok' : i.ok === false ? 'erro' : 'info';
    return `<div class="card item ${c}" style="animation-delay:${k * 35}ms"><div class="icone">${ICONES[c]}</div><div><b>${esc(i.item.replace(/^Programa: /, ''))}</b><p>${esc(i.detalhe)}</p></div></div>`;
  };
  const sis = itens.filter(i => !i.item.startsWith('Programa:') && i.item !== 'programas.json');
  const prog = itens.filter(i => i.item.startsWith('Programa:') || i.item === 'programas.json');
  if (!itens.length) {
    const vazio = ocupado ? '<div class="esqueleto"></div>'.repeat(4) : `<p class="nota">${conectado ? 'Clique em Verificar agora.' : 'Notebook não conectado.'}</p>`;
    $('#ver-sistema').innerHTML = vazio; $('#ver-programas').innerHTML = ocupado ? '<div class="esqueleto"></div>'.repeat(3) : '';
  } else {
    $('#ver-sistema').innerHTML = sis.map(card).join('');
    $('#ver-programas').innerHTML = prog.map(card).join('') || '<p class="nota">Sem lista de programas.</p>';
  }
  // Saude
  const ok = itens.filter(i => i.ok === true).length, er = itens.filter(i => i.ok === false).length, inf = itens.length - ok - er;
  $('#s-ok').textContent = ok; $('#s-erro').textContent = er; $('#s-info').textContent = inf;
  const total = ok + er, pct = total ? Math.round(ok / total * 100) : 0;
  $('#saude-pct').textContent = total ? pct + '%' : '—';
  $('#anel').style.strokeDashoffset = 314 - 314 * pct / 100;
  $('#anel').style.stroke = !total ? 'var(--laranja)' : er ? (pct >= 70 ? 'var(--warn)' : 'var(--erro)') : 'var(--ok)';
  $('#saude-hora').textContent = em || '—';
  badge('#badge-ver', er);
}

// ---------------- Estado geral ----------------
let avisoUlt = 0, primeiro = true, conectadoAntes = null, ultimoEstado = null;
function aplicar(e) {
  ultimoEstado = e;
  desenharPendrives(e.pendrives || [], (e.ocupado || []).includes('montar'));
  // Conexao
  const on = !!e.conectado;
  $('#pilula').className = 'pilula ' + (on ? 'on' : 'off');
  $('#ferr-note-status').textContent = on ? `Conectado · ${e.info?.nome || e.alvo || ''}` : `Nenhum notebook no cabo · ${(e.maquinas || []).length} na lista`;
  $('#pilula span').textContent = on ? (e.info?.nome ? `Conectado · ${e.info.nome}` : 'Conectado') : 'Notebook não conectado';
  $('#heroi').classList.toggle('on', on);
  $('#h-nome').textContent = on ? (e.info?.nome || 'Conectando…') : 'Não conectado';
  desenharMaquinas(e);
  $('#h-rotulo').textContent = 'NOTEBOOK · ' + (e.alvo || 'aguardando');
  $('#h-desc').textContent = on ? `Respondendo em ${e.alvo} pelo cabo. Log e verificação ao vivo.` :
    !e.pc?.ok ? 'Este PC ainda não está pronto para ser o servidor da rede do cabo. Use “Configurar este PC”.' :
    'Ligue o cabo no notebook: ele recebe o IP sozinho e aparece em Máquinas na rede.';
  $('#h-fab').textContent = e.info?.fabricante || '—'; $('#h-mod').textContent = e.info?.modelo || '—'; $('#h-ser').textContent = e.info?.serie || '—';
  if (conectadoAntes !== null && conectadoAntes !== on) toast(on ? 'Notebook conectado!' : 'Notebook desconectado.', on ? 'ok' : 'warn');
  conectadoAntes = on;

  // Este PC / ajustes
  const pcOk = !!e.pc?.ok;
  for (const s of ['#pc-tag', '#aj-pc-tag']) { $(s).textContent = pcOk ? 'pronto' : e.pc?.temIp ? 'reconfigurar' : 'sem IP'; $(s).className = 'tag ' + (pcOk ? 'ok' : 'warn'); }
  $('#pc-desc').textContent = pcOk ? `Servidor da rede do cabo no adaptador “${e.pc.adaptador}” (192.168.50.1).` : 'Falta: ' + (e.pc?.falta || []).join('; ') + '. Clique em Configurar este PC.';
  $('#aj-cred-tag').textContent = e.cred ? 'carregada' : 'faltando'; $('#aj-cred-tag').className = 'tag ' + (e.cred ? 'ok' : 'erro');
  $('#aj-cred').textContent = e.credArq || 'Nenhum arquivo escolhido.';
  const ki = e.kitInfo || {}, kitAt = (e.ocupado || []).includes('kit');
  $('#aj-kit-tag').textContent = kitAt ? 'atualizando' : !e.kit ? 'faltando' : ki.versao ? 'v' + ki.versao : 'ok';
  $('#aj-kit-tag').className = 'tag ' + (e.kit && !ki.erro ? 'ok' : 'warn');
  $('#aj-kit').textContent = !e.kit ? 'Sem internet e sem cópia guardada.' : ki.fonte === 'github'
    ? `GitHub${ki.quando ? ' · conferido ' + ki.quando : ''}${ki.erro ? ' · sem internet agora, usando a cópia' : ''}` : 'Cópia do projeto neste PC (GitHub ainda não respondeu)';
  badge('#badge-aj', (e.cred ? 0 : 1) + (pcOk ? 0 : 1));
  $('#versao').textContent = 'v' + e.versao;

  // Etapas
  const est = estadoEtapas(e.etapa, on);
  desenharEtapas('#lt-central', est); desenharEtapas('#lt-inst', est);
  $('#etapa-nota').textContent = est.nota; $('#etapa-tag').textContent = est.tag[0]; $('#etapa-tag').className = 'tag ' + est.tag[1];
  $('#log-arq').textContent = e.etapa?.Arquivo ? `${e.etapa.Arquivo} · ${e.log.fim} linhas` : '—';

  // Log
  const reinicio = e.log.ger !== logGer;
  if (reinicio || e.log.linhas.length) addLog(e.log.linhas, reinicio);
  logGer = e.log.ger; logFim = e.log.fim;

  // Verificacao
  const ocup = e.ocupado || [];
  desenharPainel(e.painel || [], on, ocup.includes('painel'), e.painelEm);
  $('#btn-diag').classList.toggle('girando', ocup.includes('diag'));

  // Avisos
  for (const a of e.avisos || []) {
    if (a.id <= avisoUlt) continue;
    avisoUlt = a.id; addAtividade(a);
    if (!primeiro && (a.nivel === 'erro' || a.nivel === 'ok')) toast(a.texto, a.nivel);
  }
  primeiro = false;
}

let falhas = 0;
async function ciclo() {
  try {
    const e = await api(`/api/estado?log=${logFim}&ger=${logGer}&aviso=${avisoUlt}`);
    aplicar(e); falhas = 0;
  } catch {
    if (++falhas === 3) toast('O motor do Armagedon parou. Feche e abra o app de novo.', 'erro');
  }
  setTimeout(ciclo, 1000);
}

window.addEventListener('pagehide', () => {
  if (!DEMO) fetch('/api/sair', { method: 'POST', keepalive: true, headers: { 'X-Armagedon': TOKEN } });
});

// ---------------- Abertura ----------------
window.addEventListener('load', () => {
  moverIndicador();
  setTimeout(() => { $('#abertura').classList.add('sai'); moverIndicador(); }, DEMO ? 1500 : 1900);
  ciclo();
});

// ---------------- Modo demonstracao (abrir o index.html direto ou com #demo) ----------------
let demoT = 0, demoLog = [], demoAv = [];
function demoApi(caminho, corpo) {
  if (corpo?.acao === 'lerConfig') return Promise.resolve({ ok: true, config: { pasta: 'C:\\…\\instaladores-locais', existe: true, wifiNome: 'GlobalLED-Oficina', prefixo: 'GLED-', hora: '00:30', anydeskDefinida: true, wifiSenhaDefinida: true, senhaTesteDefinida: true,
    programas: [{ nome: 'AnyDesk', arquivo: 'AnyDesk.exe', mb: 5 }, { nome: 'LedVision', arquivo: 'LEDVISION_Setup_x64_9.6.49150.exe', mb: 210 }, { nome: 'NovaLCT', arquivo: 'NovaLCT V5.9.2.exe', mb: 160 }, { nome: 'LED Tool', arquivo: 'LEDToolSetupV2.5.1.6build261020_EN.exe', mb: 95 }, { nome: 'LEDBatchController', arquivo: '', mb: 0 }] } });
  if (corpo) return Promise.resolve({ ok: true, msg: `(demonstração) ${corpo.acao}` });
  demoT++;
  const base = ['=== MODO AUTOMATICO v3.8.0 - etapa Configurar ===', '10:41:02  [OK]   Wi-Fi conectado: GlobalLED-Oficina', '10:41:05         Instalando AnyDesk...',
    '10:41:40  [OK]   AnyDesk instalado (ID 1 638 581 484)', '10:41:41         Instalando LedVision...', '10:42:30  [!]    LedVision pediu reinicio; seguindo',
    '10:42:31  [OK]   LedVision abre com o Windows COMO ADMINISTRADOR', '10:42:33         Copiando LED Tool...', '10:43:10  [ERRO] NovaLCT: instalador nao encontrado', '10:43:12  [OK]   Energia e desempenho aplicados'];
  if (demoT % 2 === 0 && demoLog.length < base.length) demoLog.push(base[demoLog.length]);
  if (demoT === 2) demoAv.push({ id: 1, hora: '10:41:00', nivel: 'ok', texto: 'Notebook respondeu no cabo.' });
  const on = demoT > 1;
  return Promise.resolve({
    versao: '1.0.0', conectado: on, alvo: '192.168.50.10', dhcp: { ativo: true, erro: '' },
    maquinas: [{ ip: '192.168.50.10', nome: 'GLED-PE0G44PH', online: on }, { ip: '192.168.50.11', nome: 'GLED-PF3K21XA', online: true }, { ip: '192.168.50.12', nome: 'DESKTOP-8H2LQ0', online: false }], pc: { ok: true, temIp: true, adaptador: 'Ethernet 2', falta: [] }, cred: true, credArq: 'C:\\…\\instaladores-locais\\rede-teste.json', kit: 'C:\\…\\public\\downloads',
    info: on ? { nome: 'GLED-PE0G44PH', fabricante: 'LENOVO', modelo: 'IdeaPad 82X5', serie: 'PE0G44PH' } : null,
    etapa: { Rodando: on ? 'Configurar' : '', Agendada: '', Arquivo: 'auto-Configurar-20261126-104100.log', Total: demoLog.length },
    painel: on ? [
      { item: 'AnyDesk', ok: true, detalhe: 'ID 1638581484 (servico: Running)' }, { item: 'LedVision', ok: true, detalhe: 'aberto como administrador' },
      { item: 'LED Tool', ok: false, detalhe: 'LED Tool: 1 processo(s), nginx: 0, porta 9090: FECHADA' }, { item: 'Logon automatico', ok: true, detalhe: 'AutoAdminLogon=1 usuario=Global' },
      { item: 'Rede de teste', ok: null, detalhe: 'LIGADA (IP 192.168.50.2 em Ethernet 2)' }, { item: 'Programa: AnyDesk', ok: true, detalhe: 'OK 2 min' },
      { item: 'Programa: LedVision', ok: true, detalhe: 'OK 1 min' }, { item: 'Programa: NovaLCT', ok: false, detalhe: 'SEM INSTALADOR' }] : [],
    painelEm: on ? '10:43:20' : '', ocupado: [], pendrives: [{ unidade: 'E:', nome: 'GLOBAL LED', totalGb: 57.3, livreGb: 41.2, modo: 'teste' }],
    log: { ger: 1, fim: demoLog.length, linhas: demoLog.slice(logGer === 1 ? logFim : 0) },
    avisos: demoAv,
  });
}
