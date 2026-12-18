// ARMAGEDON - Simulador de painel. Roda todo aqui na tela (sem internet).
// Regras (fichas NovaStar): cada porta de rede leva ate 650.000 px a 60Hz/8 bits;
// a 10 bits cai pela metade. Baixar a frequencia aumenta a carga por porta
// (estimativa proporcional: 650k x 60/Hz). Um gabinete nunca e dividido entre portas.
'use strict';
(() => {
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const n = (v, d = 0) => Number(v).toLocaleString('pt-BR', { minimumFractionDigits: d, maximumFractionDigits: d });
const PORTA_BASE = 650000, TENSAO = 220, FP = 0.9, USO_DISJ = 0.8, LIMITE_C13 = 10;
const CORES = ['#F75105', '#3DDC97', '#6EA8FF', '#FFC145', '#C77DFF', '#FF6B9A', '#4DD8E0', '#B5E655', '#FF9F5A', '#8FA3FF', '#E8E36B', '#5EEAD4'];

const CAT_VERSAO = 2;   // sobe quando as fichas mudam: atualiza os modelos padrao sem perder ordem/ativos
const PADRAO = {
  gab: { nome: 'DS-D4025CS-1F (sem flat)', larguraMm: 640, alturaMm: 480, modH: 2, modV: 3, modPxL: 128, modPxA: 64,
         fonteNome: 'DS-DP320F1-5V/N', fonteV: 5, fonteA: 40, fontes: 1, eficiencia: 85, medioPct: 35, pesoKg: 0 },
  procs: [
    { nome: 'VC2', portas: 2, total: 1.3, ativo: true, obs: 'tudo em um' },
    { nome: 'MCTRL300', portas: 2, total: 1.3, ativo: true, obs: 'enviadora, precisa de PC (ficha: 650 mil px por porta, entrada 1920×1200)' },
    { nome: 'MCTRL600', portas: 4, total: 2.3, ativo: true, fixo: true, obs: 'enviadora; total limitado pela entrada 1920×1200' },
    { nome: 'VC4', portas: 4, total: 2.6, ativo: true, maxL: 3840, maxA: 1920, obs: 'tudo em um (ficha: até 3840 de largura e 1920 de altura)' },
    { nome: 'VC10', portas: 10, total: 6.5, ativo: true, maxL: 10240, maxA: 8192, obs: 'tudo em um' },
    { nome: 'VX1000', portas: 10, total: 6.5, ativo: true, maxL: 10240, maxA: 8192, obs: 'tudo em um' },
    { nome: 'H2', portas: 32, total: 20.8, ativo: true, obs: '2 placas 16×RJ45' },
    { nome: 'H5', portas: 48, total: 31.2, ativo: true, obs: '3 placas 16×RJ45' },
  ],
};
let cat = carregar();
function carregar() {
  try {
    const c = JSON.parse(localStorage.getItem('arm-catalogo'));
    if (c?.gab && c?.procs) {
      if (c.versao !== CAT_VERSAO) for (const p of c.procs) {
        const d = PADRAO.procs.find(x => x.nome === p.nome);
        if (d) for (const k of ['portas', 'total', 'maxL', 'maxA', 'fixo', 'obs']) { if (k in d) p[k] = d[k]; else delete p[k]; }
      }
      return { versao: CAT_VERSAO, gab: { ...PADRAO.gab, ...c.gab }, procs: c.procs };
    }
  } catch { }
  return { versao: CAT_VERSAO, ...structuredClone(PADRAO) };
}
const salvar = () => localStorage.setItem('arm-catalogo', JSON.stringify(cat));

// ---------------- Calculo ----------------
function dadosGab() {
  const g = cat.gab;
  const pxL = g.modH * g.modPxL, pxA = g.modV * g.modPxA;
  const saida = g.fonteV * g.fonteA * g.fontes;            // W na saida da fonte (5V x 40A)
  const entrada = saida / (g.eficiencia / 100);            // W puxados da tomada no maximo
  return { ...g, pxL, pxA, px: pxL * pxA, saida, entrada };
}
const capPorta = (hz, bits) => Math.floor(PORTA_BASE * 60 / hz / (bits == 10 ? 2 : 1));
function capTotal(p, hz, bits) { return p.fixo ? p.total * 1e6 / (bits == 10 ? 2 : 1) : p.total * 1e6 * 60 / hz / (bits == 10 ? 2 : 1); }

function avaliar(p, cols, rows, g, hz, bits, portasFix) {
  const porPorta = Math.floor(capPorta(hz, bits) / g.px);
  const N = cols * rows, pxL = cols * g.pxL, pxA = rows * g.pxA;
  const portas = portasFix || (porPorta ? Math.ceil(N / porPorta) : Infinity);
  const tot = capTotal(p, hz, bits);
  const motivos = [];
  if (portas > p.portas) motivos.push(`precisa de ${portas} portas, tem ${p.portas}`);
  if (N * g.px > tot) motivos.push(`${n(N * g.px / 1e6, 2)} mi px, aguenta ${n(tot / 1e6, 2)} mi`);
  if (p.maxL && pxL > p.maxL) motivos.push(`largura ${pxL} px > ${p.maxL}`);
  if (p.maxA && pxA > p.maxA) motivos.push(`altura ${pxA} px > ${p.maxA}`);
  const uso = Math.max(portas / p.portas, N * g.px / tot);
  return { p, ok: !motivos.length, motivos, uso, portas, porPorta };
}

function calcular(f) {
  const g = dadosGab();
  let cols, rows, aviso = '';
  if (f.modo === 'medida') {
    const L = Math.max(0.1, +f.largura || 0), A = Math.max(0.1, +f.altura || 0);
    cols = Math.max(1, Math.round(L * 1000 / g.larguraMm)); rows = Math.max(1, Math.round(A * 1000 / g.alturaMm));
    const rl = cols * g.larguraMm / 1000, ra = rows * g.alturaMm / 1000;
    const dif = (a, b) => Math.abs(a - b) < 0.005 ? 'exato' : `${a > b ? '+' : '−'}${n(Math.abs(a - b) * 100, 0)} cm`;
    const opc = (c, r) => `${c}×${r} = ${n(c * g.larguraMm / 1000, 2)} × ${n(r * g.alturaMm / 1000, 2)} m`;
    const alt = [];
    for (const [c, r] of [[Math.floor(L * 1000 / g.larguraMm), rows], [Math.ceil(L * 1000 / g.larguraMm), rows], [cols, Math.floor(A * 1000 / g.alturaMm)], [cols, Math.ceil(A * 1000 / g.alturaMm)]])
      if (c > 0 && r > 0 && (c !== cols || r !== rows) && !alt.includes(opc(c, r))) alt.push(opc(c, r));
    aviso = `<b>${cols} × ${rows} gabinetes</b> → ${n(rl, 2)} × ${n(ra, 2)} m (largura ${dif(rl, L)}, altura ${dif(ra, A)})` +
            (alt.length ? `<small>Outras opções: ${alt.map(esc).join(' · ')}</small>` : '');
  } else {
    cols = Math.min(200, Math.max(1, Math.round(+f.cols || 1))); rows = Math.min(200, Math.max(1, Math.round(+f.rows || 1)));
  }
  const N = cols * rows, hz = +f.hz, bits = +f.bits, brilho = Math.min(100, Math.max(10, +f.brilho || 100)) / 100;
  const porPorta = Math.floor(capPorta(hz, bits) / g.px);
  const iGab = g.entrada / (TENSAO * FP);   // energia: pelo maximo da fonte (o brilho pode subir depois)
  const porCircuito = Math.max(1, Math.floor(f.disj * USO_DISJ / iGab));
  const porCorrente = Math.max(1, Math.min(porCircuito, Math.floor(LIMITE_C13 * USO_DISJ / iGab)));
  // Cabos: automatico (uniforme) ou desenhados a mao
  const chave = `${cols}x${rows}`;
  const man = desenhos[chave] || {};
  const autoRede = distribuir(cols, rows, porPorta), autoEnergia = distribuir(cols, rows, porCorrente);
  const usar = (lista, lim) => lista && lista.length && lista.every(c => c.length <= lim) ? lista : null;
  const redeMan = usar(man.rede, porPorta), energiaMan = usar(man.energia, porCorrente);
  const rede = redeMan || autoRede, correntesL = energiaMan || autoEnergia;
  const faltaRede = redeMan ? N - redeMan.flat().length : 0, faltaEnergia = energiaMan ? N - energiaMan.flat().length : 0;
  const portasUsadas = rede.length + (faltaRede && porPorta ? Math.ceil(faltaRede / porPorta) : 0);
  // Correntes de forca agrupadas em disjuntores, sem passar do limite de cada um
  const circuitoDaCorrente = []; let circuitos = 0, soma = Infinity;
  for (const c of correntesL) { if (soma + c.length > porCircuito) { circuitos++; soma = 0; } soma += c.length; circuitoDaCorrente.push(circuitos - 1); }
  if (faltaEnergia) circuitos += Math.ceil(faltaEnergia / porCircuito);
  const correntes = correntesL.length + (faltaEnergia ? Math.ceil(faltaEnergia / porCorrente) : 0);
  // Processadora (com a quantidade de cabos de rede de verdade)
  const ativos = cat.procs.filter(p => p.ativo);
  const aval = ativos.map(p => avaliar(p, cols, rows, g, hz, bits, portasUsadas));
  const esc1 = aval.find(a => a.ok) || null;
  // Da pra usar uma menor baixando a frequencia?
  let sugestao = null;
  const idx = esc1 ? ativos.indexOf(esc1.p) : ativos.length;
  for (const hz2 of [50, 40, 30].filter(h => h < hz)) {
    for (const p of ativos.slice(0, idx)) {
      const a = avaliar(p, cols, rows, g, hz2, bits);
      if (a.ok) { sugestao = { ...a, hz: hz2 }; break; }
    }
    if (sugestao) break;
  }  const pMax = N * g.entrada * brilho, pMed = pMax * g.medioPct / 100, pDim = N * g.entrada;
  return { g, cols, rows, N, hz, bits, brilho, aviso, aval, esc: esc1, sugestao, porPorta, portasUsadas, chave,
           cabosRede: rede, correntesL, circuitoDaCorrente, manualRede: !!redeMan, manualEnergia: !!energiaMan, faltaRede, faltaEnergia,
           iGab, porCircuito, porCorrente, circuitos, correntes, pMax, pMed, pDim,
           iTotal: pDim / (TENSAO * FP), rede: f.rede, disj: +f.disj,
           pxL: cols * g.pxL, pxA: rows * g.pxA, mL: cols * g.larguraMm / 1000, mA: rows * g.alturaMm / 1000 };
}

// ---------------- Distribuicao uniforme ----------------
// Mesma quantidade de gabinetes em cada cabo, de preferencia em colunas (ou
// linhas) inteiras, sem nunca usar mais cabos que o minimo necessario.
function distribuir(cols, rows, lim) {
  const N = cols * rows;
  if (lim < 1) { const r = []; for (let c = 0; c < cols; c++) for (let l = 0; l < rows; l++) r.push([[c, l]]); return r; }
  const minimo = Math.ceil(N / lim);
  const partes = (total, k) => { const b = Math.floor(total / k), x = total % k; return Array.from({ length: k }, (_, i) => b + (i < x ? 1 : 0)); };
  if (rows <= lim && Math.ceil(cols / Math.floor(lim / rows)) === minimo) {
    let c0 = 0;
    return partes(cols, minimo).map(q => { const cabo = []; for (let c = c0; c < c0 + q; c++) for (let i = 0; i < rows; i++) cabo.push([c, (c - c0) % 2 ? rows - 1 - i : i]); c0 += q; return cabo; });
  }
  if (cols <= lim && Math.ceil(rows / Math.floor(lim / cols)) === minimo) {
    let l0 = 0;
    return partes(rows, minimo).map(q => { const cabo = []; for (let l = l0; l < l0 + q; l++) for (let i = 0; i < cols; i++) cabo.push([(l - l0) % 2 ? cols - 1 - i : i, l]); l0 += q; return cabo; });
  }
  const ordem = [];
  for (let c = 0; c < cols; c++) for (let i = 0; i < rows; i++) ordem.push([c, c % 2 ? rows - 1 - i : i]);
  let k = 0; return partes(N, minimo).map(q => ordem.slice(k, k += q));
}

// ---------------- Cabos desenhados a mao ----------------
let desenhos = {}; try { desenhos = JSON.parse(localStorage.getItem('arm-sim-cabos')) || {}; } catch { }
const salvarDesenhos = () => localStorage.setItem('arm-sim-cabos', JSON.stringify(desenhos));
let editando = false, caboAtual = 0, arrastando = false;
function listaManual(r, criar) {
  const d = desenhos[r.chave] || (criar ? (desenhos[r.chave] = {}) : null);
  if (!d) return null;
  if (!d[camada] && criar) d[camada] = [];
  return d[camada] || null;
}
const limite = r => camada === 'rede' ? r.porPorta : r.porCorrente;
const vizinho = (a, b) => Math.abs(a[0] - b[0]) + Math.abs(a[1] - b[1]) === 1;
function tocar(c, l, inicio) {
  const r = ultimo, lista = listaManual(r, true), lim = limite(r);
  const dono = lista.findIndex(cb => cb.some(p => p[0] === c && p[1] === l));
  if (dono >= 0) {
    if (!inicio) return;
    const cb = lista[dono], ult = cb[cb.length - 1];
    if (ult[0] === c && ult[1] === l) { cb.pop(); if (!cb.length) lista.splice(dono, 1); caboAtual = Math.max(0, Math.min(dono, lista.length - 1)); }
    else caboAtual = dono;
  } else {
    let cb = lista[caboAtual];
    const cabe = cb && cb.length < lim && (!cb.length || vizinho(cb[cb.length - 1], [c, l]));
    if (!cabe) {
      if (!inicio && cb && cb.length < lim) return;          // arrastando para longe: ignora
      lista.push(cb = []); caboAtual = lista.length - 1;
    }
    cb.push([c, l]);
  }
  salvarDesenhos(); atualizar();
}

// ---------------- Desenho ----------------
let camada = 'rede';
function desenhar(r) {
  const W = 64, H = 48, g = r.g, larg = r.cols * W, alt = r.rows * H;
  const manual = camada === 'rede' ? r.manualRede : r.manualEnergia;
  const cabos = editando ? (listaManual(r, false) || []) : (camada === 'rede' ? r.cabosRede : r.correntesL);
  const dono = new Map(); cabos.forEach((cb, k) => cb.forEach(p => dono.set(p.join(), k)));
  const lim = limite(r);
  let s = `<svg viewBox="-6 -6 ${larg + 12} ${alt + 12}" class="sim-svg ${editando ? 'editando' : ''}" preserveAspectRatio="xMidYMid meet">`;
  for (let c = 0; c < r.cols; c++) for (let l = 0; l < r.rows; l++) {
    const k = dono.get(`${c},${l}`), x = c * W, y = l * H, cor = k === undefined ? '#A9AFAF' : CORES[k % CORES.length];
    s += `<g data-c="${c}" data-l="${l}"><rect x="${x + 1}" y="${y + 1}" width="${W - 2}" height="${H - 2}" rx="2" fill="${cor}" fill-opacity="${k === undefined ? .04 : .16}" stroke="${cor}" stroke-opacity="${k === undefined ? .3 : .55}" stroke-width=".8" ${k === undefined ? 'stroke-dasharray="3 2"' : ''}/>`;
    for (let m = 1; m < g.modH; m++) s += `<line x1="${x + m * W / g.modH}" y1="${y + 3}" x2="${x + m * W / g.modH}" y2="${y + H - 3}" stroke="#A9AFAF" stroke-opacity=".14" stroke-width=".5"/>`;
    for (let m = 1; m < g.modV; m++) s += `<line x1="${x + 3}" y1="${y + m * H / g.modV}" x2="${x + W - 3}" y2="${y + m * H / g.modV}" stroke="#A9AFAF" stroke-opacity=".14" stroke-width=".5"/>`;
    s += '</g>';
  }
  const raio = Math.max(5, Math.min(9, larg / 60));
  cabos.forEach((pts, k) => {
    if (!pts.length) return;
    const c = CORES[k % CORES.length], cheio = pts.length >= lim;
    const d = pts.map(([cx, cy], j) => `${j ? 'L' : 'M'}${cx * W + W / 2} ${cy * H + H / 2}`).join(' ');
    s += `<path d="${d}" fill="none" stroke="${c}" stroke-width="${editando && k === caboAtual ? 3 : 2}" stroke-linejoin="round" class="sim-fio"/>`;
    const [x0, y0] = pts[0], [x1, y1] = pts[pts.length - 1];
    const rot = camada === 'rede' ? k + 1 : `C${(r.circuitoDaCorrente[k] ?? 0) + 1}`;
    s += `<circle cx="${x0 * W + W / 2}" cy="${y0 * H + H / 2}" r="${raio}" fill="${c}"/><text x="${x0 * W + W / 2}" y="${y0 * H + H / 2}" class="sim-num" font-size="${raio * 1.1}">${rot}</text>`;
    if (pts.length > 1) s += `<circle cx="${x1 * W + W / 2}" cy="${y1 * H + H / 2}" r="${raio * .45}" fill="none" stroke="${c}" stroke-width="1.5"/>`;
    s += `<text x="${x0 * W + W / 2}" y="${y0 * H + H / 2 + raio + 6}" class="sim-cont" font-size="${raio * .9}" fill="${cheio ? '#FFC145' : c}">${pts.length}/${lim}</text>`;
  });
  s += '</svg>';
  $('#sim-desenho').innerHTML = s;
  const sobra = r.N - cabos.flat().length;
  const tipo = camada === 'rede' ? `cabo de rede (até ${r.porPorta} gabinetes por porta)` : `corrente de força (até ${r.porCorrente} gabinetes, ${LIMITE_C13}A do C13; C1, C2… = disjuntor)`;
  const tamanhos = cabos.map(c => c.length), unif = tamanhos.length && Math.max(...tamanhos) - Math.min(...tamanhos) <= 1;
  $('#sim-legenda').innerHTML = editando
    ? `<b>Desenhando:</b> clique num gabinete e arraste pelos vizinhos. Ao chegar em ${lim} o próximo cabo começa sozinho. Clique no fim de um cabo para desfazer o último gabinete.` +
      (sobra ? ` <span class="sim-falta">${sobra} gabinete(s) sem cabo.</span>` : ' <span class="sim-okt">Todos os gabinetes ligados.</span>')
    : `Cada cor é um ${tipo}. ${manual ? 'Desenho seu.' : unif ? 'Distribuição uniforme automática.' : 'Distribuição automática.'} ` +
      `${tamanhos.length} cabo(s): ${[...new Set(tamanhos)].sort((a, b) => b - a).map(x => `${tamanhos.filter(y => y === x).length}×${x}`).join(' + ')} gabinetes.`;
  const dm = desenhos[r.chave]?.[camada];
  $('#sim-avisocabo').textContent = dm?.length && !manual ? 'Seu desenho passou do limite com essa frequência/disjuntor: usando o automático até você ajustar.' : '';
  $('#sim-editar').textContent = editando ? 'Concluir' : 'Desenhar cabos';
  $('#sim-editar').classList.toggle('primario', editando);
  $$('.sim-so-edicao').forEach(b => b.hidden = !editando);
  $('#sim-auto').hidden = !dm;
}
function ligarDesenho() {
  const alvo = e => e.target.closest('#sim-desenho g[data-c]');
  $('#sim-desenho').addEventListener('pointerdown', e => {
    if (!editando) return; const g = alvo(e); if (!g) return;
    arrastando = true; e.preventDefault(); tocar(+g.dataset.c, +g.dataset.l, true);
  });
  $('#sim-desenho').addEventListener('pointerover', e => {
    if (!editando || !arrastando) return; const g = alvo(e); if (g) tocar(+g.dataset.c, +g.dataset.l, false);
  });
  window.addEventListener('pointerup', () => arrastando = false);
  $('#sim-editar').addEventListener('click', () => {
    editando = !editando;
    if (editando && !listaManual(ultimo, false)?.length) {
      // comeca do automatico para so ajustar o que quiser
      listaManual(ultimo, true).push(...structuredClone(camada === 'rede' ? ultimo.cabosRede : ultimo.correntesL)); salvarDesenhos();
    }
    caboAtual = Math.max(0, (listaManual(ultimo, false)?.length || 1) - 1); atualizar();
  });
  $('#sim-novo').addEventListener('click', () => { const l = listaManual(ultimo, true); if (l[l.length - 1]?.length !== 0) l.push([]); caboAtual = l.length - 1; desenhar(ultimo); });
  $('#sim-limpar').addEventListener('click', () => { listaManual(ultimo, true).length = 0; caboAtual = 0; salvarDesenhos(); atualizar(); });
  $('#sim-auto').addEventListener('click', () => {
    const d = desenhos[ultimo.chave]; if (d) delete d[camada]; editando = false; salvarDesenhos(); atualizar();
  });
}
// ---------------- Tela ----------------
const form = () => $('#sim-form');
let ultimo = null, avisoMedida = '';
function lerForm() { return { ...Object.fromEntries(new FormData(form())), modo: 'gabinetes', bits: 8 }; }
function atualizar() {
  const r = ultimo = calcular(lerForm());
  const g = r.g;
  $('#sim-gab-nome').textContent = g.nome;
  $('#sim-ajuste').innerHTML = avisoMedida ? `<div class="sim-caixa">${avisoMedida}</div>` : '';
  $('#sim-tamanho').innerHTML = `<b>${r.N} gabinetes</b> · ${n(r.mL, 2)} × ${n(r.mA, 2)} m · ${r.pxL} × ${r.pxA} px`;
  $$('#sim-hz button').forEach(b => b.classList.toggle('ativo', +b.dataset.hz === r.hz));
  // Processadora
  const e = r.esc;
  const estado = !e ? ['nenhuma cabe', 'erro'] : e.uso > 1 ? ['não cabe', 'erro'] : e.uso > 0.85 ? ['no limite', 'warn'] : ['com folga', 'ok'];
  $('#sim-proc-tag').textContent = e ? `${e.p.nome} · ${estado[0]}` : estado[0]; $('#sim-proc-tag').className = 'tag ' + estado[1];
  const linhas = r.aval.map(a => `<li class="${a === e ? 'escolhida' : ''}"><i class="ponto ${a.ok ? (a.uso > 0.85 ? 'warn' : 'ok') : 'erro'}"></i>${esc(a.p.nome)}<small>${a.ok ? `${a.portas}/${a.p.portas} portas · ${n(a.uso * 100)}% usado` : esc(a.motivos[0])}</small></li>`).join('');
  $('#sim-proc').innerHTML = (e ? `<div class="sim-escolha"><b>${esc(e.p.nome)}</b><span>${esc(e.p.obs || '')}</span>
      <div class="sim-barra"><i style="width:${Math.min(100, e.uso * 100)}%" class="${estado[1]}"></i></div>
      <small>${e.portas} de ${e.p.portas} portas · ${n(r.N * g.px / 1e6, 2)} de ${n(capTotal(e.p, r.hz, r.bits) / 1e6, 2)} mi px a ${r.hz}Hz/${r.bits} bits · ${r.porPorta} gabinetes por cabo</small></div>`
      : `<div class="sim-escolha"><b>Nenhuma processadora do catálogo dá conta</b><span>Baixe a frequência, divida o painel ou ative outra no Catálogo.</span></div>`) +
    (r.sugestao ? `<div class="sim-caixa dica">Dá para usar a <b>${esc(r.sugestao.p.nome)}</b> baixando para <b>${r.sugestao.hz}Hz</b> (${r.sugestao.portas}/${r.sugestao.p.portas} portas, ${n(r.sugestao.uso * 100)}% usado). Teste a imagem antes: frequência baixa pode tremular em câmera.<div class="botoes"><button class="btn" data-usarhz="${r.sugestao.hz}">Usar a ${esc(r.sugestao.p.nome)} a ${r.sugestao.hz}Hz</button></div></div>` : '') +
    `<ul class="lista-inst sim-procs">${linhas}</ul>`;
  // Numeros
  const fase = r.rede === 'ff';
  const cart = (rot, val, sub, cls = '') => `<div class="card sim-num-card ${cls}"><small>${rot}</small><b>${val}</b><span>${sub}</span></div>`;
  $('#sim-numeros').innerHTML =
    cart('Tamanho', `${n(r.mL, 2)} × ${n(r.mA, 2)} m`, `${r.cols} × ${r.rows} = ${r.N} gabinetes · ${n(r.mL * r.mA, 2)} m²`) +
    cart('Resolução', `${r.pxL} × ${r.pxA}`, `${n(r.pxL * r.pxA / 1e6, 2)} mi px · ${proporcao(r.pxL, r.pxA)}`) +
    cart('Consumo máximo', `${n(r.pMax / 1000, 2)} kW`, `brilho ${n(r.brilho * 100)}% · ${n(g.entrada * r.brilho)} W por gabinete`, 'laranja') +
    cart('Consumo médio', `${n(r.pMed / 1000, 2)} kW`, `vídeo normal (~${g.medioPct}% do máx.) · ${n(r.pMed / 1000, 2)} kWh por hora`) +
    cart(fase ? 'Corrente em cada fase' : 'Corrente na fase', `${n(r.iTotal, 1)} A`, fase ? 'as duas fases levam a mesma corrente' : '220V fase + neutro', 'laranja') +
    cart('Disjuntores', `${r.circuitos} × ${r.disj}A ${fase ? 'bipolar' : 'monopolar'}`, `até ${r.porCircuito} gabinetes por disjuntor (uso de 80%)`);
  // Material
  const mat = [
    ['Gabinetes', `${r.N} × ${g.nome}`], ['Módulos 128×64', `${r.N * g.modH * g.modV} (${g.modH}×${g.modV} por gabinete)`],
    ['Fontes', `${r.N * g.fontes} × ${g.fonteNome}`], ['Placas receptoras', `${r.N} (1 por gabinete)`],
    ['Processadora', e ? `${e.p.nome} · ${r.portasUsadas} porta(s) usada(s)` : '—'],
    ['Cabos de rede', `${r.portasUsadas} da processadora ao painel + ${Math.max(0, r.N - r.portasUsadas)} entre gabinetes`],
    ['Cabos de força', `${r.correntes} do quadro ao painel + ${Math.max(0, r.N - r.correntes)} entre gabinetes (C13/C14)`],
    ['Circuitos', `${r.circuitos} disjuntor(es) de ${r.disj}A ${fase ? 'bipolar(es) — fase + fase' : 'monopolar(es) — fase + neutro'}`],
  ];
  if (g.pesoKg > 0) mat.push(['Peso', `${n(r.N * g.pesoKg, 1)} kg (sem estrutura)`]);
  $('#sim-material').innerHTML = mat.map(([a, b]) => `<li>${esc(a)}<small>${esc(b)}</small></li>`).join('');
  desenhar(r);
}
function proporcao(l, a) {
  const q = l / a, nomes = [[16 / 9, '16:9'], [4 / 3, '4:3'], [21 / 9, '21:9'], [1, '1:1'], [9 / 16, '9:16'], [32 / 9, '32:9']];
  const [v, nome] = nomes.reduce((m, x) => Math.abs(x[0] - q) < Math.abs(m[0] - q) ? x : m);
  if (Math.abs(v - q) / v < 0.02) return `proporção ${nome}`;
  // Video 16:9 encaixado: quanto sobra
  const vl = Math.min(l, Math.round(a * 16 / 9)), va = Math.min(a, Math.round(l * 9 / 16));
  return `proporção ${n(q, 2)}:1 · vídeo 16:9 ocupa ${vl}×${va}`;
}
function resumo() {
  const r = ultimo; if (!r) return '';
  return [`SIMULACAO DE PAINEL - ${r.g.nome}`, `${r.cols} x ${r.rows} gabinetes = ${r.N} (${n(r.mL, 2)} x ${n(r.mA, 2)} m)`,
    `Resolucao: ${r.pxL} x ${r.pxA}`, `Processadora: ${r.esc ? r.esc.p.nome : 'nenhuma cabe'} (${r.hz}Hz, ${r.bits} bits, ${r.portasUsadas} portas)`,
    `Consumo maximo: ${n(r.pMax / 1000, 2)} kW | medio: ${n(r.pMed / 1000, 2)} kW`,
    `Corrente: ${n(r.iTotal, 1)} A ${r.rede === 'ff' ? 'em cada fase' : 'na fase'} | ${r.circuitos} disjuntor(es) de ${r.disj}A`,
    ...$$('#sim-material li').map(li => `- ${li.firstChild.textContent}: ${li.querySelector('small').textContent}`)].join('\n');
}

// ---------------- Catalogo ----------------
const CAMPOS_GAB = [
  ['nome', 'Modelo', 'text'], ['fonteNome', 'Fonte', 'text'], ['larguraMm', 'Largura (mm)'], ['alturaMm', 'Altura (mm)'],
  ['modH', 'Módulos na horizontal'], ['modV', 'Módulos na vertical'], ['modPxL', 'Pixels do módulo (largura)'], ['modPxA', 'Pixels do módulo (altura)'],
  ['fonteV', 'Saída da fonte (V)'], ['fonteA', 'Saída da fonte (A)'], ['fontes', 'Fontes por gabinete'], ['eficiencia', 'Eficiência da fonte (%)'],
  ['medioPct', 'Consumo médio (% do máximo)'], ['pesoKg', 'Peso do gabinete (kg, 0 = não sei)'],
];
function desenharCatalogo() {
  $('#cat-gab').innerHTML = CAMPOS_GAB.map(([k, rot, tipo]) => `<label class="campo">${rot}<input data-k="${k}" type="${tipo || 'number'}" step="any" value="${esc(cat.gab[k])}"></label>`).join('') +
    `<p class="nota" style="grid-column:span 2" id="cat-gab-res"></p>`;
  resumoGab();
  $('#cat-proc').innerHTML = `<div class="cat-linha cab"><span></span><span>Modelo</span><span>Portas</span><span>Total (mi px)</span><span></span></div>` +
    cat.procs.map((p, i) => `<div class="cat-linha" data-i="${i}">
      <label class="chave"><input type="checkbox" data-k="ativo" ${p.ativo ? 'checked' : ''}><i></i></label>
      <input data-k="nome" value="${esc(p.nome)}"><input data-k="portas" type="number" min="1" value="${p.portas}"><input data-k="total" type="number" step="0.1" value="${p.total}">
      <span class="cat-setas"><button data-mover="-1" title="Subir">▲</button><button data-mover="1" title="Descer">▼</button></span>
      <small>${esc(p.obs || '')}${p.fixo ? ' · não aumenta com Hz menor' : ''}</small></div>`).join('');
}
function resumoGab() {
  const g = dadosGab();
  $('#cat-gab-res').textContent = `${g.pxL}×${g.pxA} px por gabinete · ${n(g.saida)} W na saída da fonte → ${n(g.entrada)} W da tomada no máximo · até ${Math.floor(PORTA_BASE / g.px)} gabinetes por cabo de rede a 60Hz.`;
}
function ligarCatalogo() {
  $('#cat-gab').addEventListener('input', e => {
    const k = e.target.dataset.k; if (!k) return;
    cat.gab[k] = e.target.type === 'number' ? Math.max(0, +e.target.value || 0) : e.target.value;
    salvar(); resumoGab();
  });
  $('#cat-proc').addEventListener('input', e => {
    const k = e.target.dataset.k, i = +e.target.closest('.cat-linha')?.dataset.i; if (!k || isNaN(i)) return;
    cat.procs[i][k] = k === 'ativo' ? e.target.checked : k === 'nome' ? e.target.value : Math.max(0, +e.target.value || 0);
    salvar();
  });
  $('#cat-proc').addEventListener('click', e => {
    const b = e.target.closest('[data-mover]'); if (!b) return;
    const i = +b.closest('.cat-linha').dataset.i, j = i + +b.dataset.mover;
    if (j < 0 || j >= cat.procs.length) return;
    [cat.procs[i], cat.procs[j]] = [cat.procs[j], cat.procs[i]]; salvar(); desenharCatalogo();
  });
  $('#cat-restaurar').addEventListener('click', () => { cat = { versao: CAT_VERSAO, ...structuredClone(PADRAO) }; salvar(); desenharCatalogo(); });
}

// ---------------- Ligacoes ----------------
function ligar() {
  const f = form();
  const salvo = JSON.parse(localStorage.getItem('arm-sim') || 'null');
  if (salvo) for (const k of ['cols', 'rows', 'hz', 'rede', 'disj', 'brilho']) if (salvo[k] != null && f.elements[k]) f.elements[k].value = salvo[k];
  if (![...f.elements.brilho.options].some(o => o.value === f.elements.brilho.value)) f.elements.brilho.value = '100';
  const guardar = () => localStorage.setItem('arm-sim', JSON.stringify(lerForm()));
  const mudou = () => { guardar(); atualizar(); };
  const setHz = hz => { f.elements.hz.value = hz; mudou(); };
  f.addEventListener('input', e => {
    if (e.target.dataset.medida !== undefined) {
      const L = +f.elements.largura.value, A = +f.elements.altura.value;
      if (L > 0 && A > 0) {
        const r = calcular({ ...lerForm(), modo: 'medida', largura: L, altura: A });
        f.elements.cols.value = r.cols; f.elements.rows.value = r.rows; avisoMedida = r.aviso;
      }
    } else if (e.target.name === 'cols' || e.target.name === 'rows') avisoMedida = '';
    mudou();
  });
  $$('[data-passo]').forEach(b => b.addEventListener('click', () => {
    const i = f.elements[b.dataset.passo]; i.value = Math.min(200, Math.max(1, (+i.value || 1) + +b.dataset.d)); avisoMedida = ''; mudou();
  }));
  $$('#sim-hz button').forEach(b => b.addEventListener('click', () => setHz(b.dataset.hz)));
  $('#sim-proc').addEventListener('click', e => { const b = e.target.closest('[data-usarhz]'); if (b) setHz(b.dataset.usarhz); });  $$('#sim-camada button').forEach(b => b.addEventListener('click', () => {
    camada = b.dataset.c; $$('#sim-camada button').forEach(x => x.classList.toggle('ativo', x === b)); editando = false; desenhar(ultimo);
  }));
  $('#sim-copiar').addEventListener('click', async () => {
    try { await navigator.clipboard.writeText(resumo()); window.toast?.('Resumo copiado.', 'ok'); } catch { window.toast?.('Não consegui copiar.', 'erro'); }
  });
  ligarCatalogo(); ligarDesenho();
}

let pronto = false;
window.Simulador = {
  abrir(aba) {
    if (!pronto) { ligar(); pronto = true; }
    if (aba === 'catalogo') desenharCatalogo(); else atualizar();
  },
  calcular, _cat: () => cat,
};
})();
