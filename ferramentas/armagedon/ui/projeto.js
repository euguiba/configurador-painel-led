// ARMAGEDON - Projeto livre: monta a parede modulo a modulo e mostra onde
// fica cada receiving, cada fonte e cada cabo (flat, DC, AC e rede).
// Tudo em milimetros, na vista de frente.
'use strict';
(() => {
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const n = (v, d = 0) => Number(v).toLocaleString('pt-BR', { minimumFractionDigits: d, maximumFractionDigits: d });
const CORES = ['#F75105', '#3DDC97', '#6EA8FF', '#FFC145', '#C77DFF', '#FF6B9A', '#4DD8E0', '#B5E655', '#FF9F5A', '#8FA3FF', '#E8E36B', '#5EEAD4'];
const cor = i => CORES[((i % CORES.length) + CORES.length) % CORES.length];

const MODULOS = {
  P4:    { nome: 'Módulo P4 (320×160)',   mmL: 320, mmA: 160, pxL: 80,  pxA: 40,  ligacao: 'cascata', modsRC: 6, modsFonte: 6 },
  'P2.5': { nome: 'Módulo P2,5 (320×160)', mmL: 320, mmA: 160, pxL: 128, pxA: 64, ligacao: 'direto', modsRC: 12, modsFonte: 12 },
};
// Fichas NovaStar: 512x384 com CI comum (512x512 com CI PWM)
const RECEIVINGS = { 'MRV416-N': { jh: 16, pxL: 512, pxA: 384 }, 'MRV412-N': { jh: 12, pxL: 512, pxA: 384 } };
const FLATS = [250, 400, 800];                 // mm
const DC = [[550, '55 cm'], [1500, '1,5 m']];  // cabo DC da fonte ao modulo
const FOLGA = 0.82;                            // o cabo nao vai esticado
const JUMPER_AC = 1000, PATCH = 1500, PORTA = 650000, W_FONTE = 235, V = 220, FP = 0.9;

const PADRAO = { travado: false, ligacao: 'cascata', modelo: 'P4', cols: 8, rows: 9, cel: null, modsRC: 6, rc: 'MRV416-N', modsFonte: 6, fontesCirc: 8, disj: 20, rcs: null, fontes: null };
let P = carregar();
function carregar() {
  try { const p = JSON.parse(localStorage.getItem('arm-projeto')); if (p?.modelo) return { ...PADRAO, ...p }; } catch { }
  return { ...PADRAO };
}
const salvar = () => localStorage.setItem('arm-projeto', JSON.stringify(P));
const M = () => MODULOS[P.modelo] || MODULOS.P4;
const k = (c, l) => `${c},${l}`;
const cl = s => s.split(',').map(Number);
function celulas() { if (!P.cel) { P.cel = []; for (let l = 0; l < P.rows; l++) for (let c = 0; c < P.cols; c++) P.cel.push(k(c, l)); } return P.cel; }
const centro = key => { const [c, l] = cl(key), m = M(); return [c * m.mmL + m.mmL / 2, l * m.mmA + m.mmA / 2]; };
const dist = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
// Flat: da receiving ate a borda mais proxima do modulo + ~8 cm ate o conector
const CONECTOR = 80;
function distFlat(key, p) { const [c, l] = cl(key), m = M(); const x0 = c * m.mmL, y0 = l * m.mmA;
  const dx = Math.max(x0 - p[0], 0, p[0] - (x0 + m.mmL)), dy = Math.max(y0 - p[1], 0, p[1] - (y0 + m.mmA)); return Math.hypot(dx, dy) + CONECTOR; }

// ---------------- Distribuicao automatica ----------------
// Divide a parede em blocos de N modulos (bw x bh). Escolhe o formato que
// gera menos grupos e que a receiving aguenta (JH = linhas do bloco).
function blocos(N, valido, alturaPreferida, formato) {
  const cel = new Set(celulas());
  let melhor = null;
  for (let bw = 1; bw <= N; bw++) {
    if (!formato && N % bw) continue;
    if (formato && bw !== formato[0]) continue;
    const bh = formato ? formato[1] : N / bw;
    if (!formato && valido && !valido(bw, bh)) continue;
    const grupos = [];
    for (let by = 0; by * bh < P.rows; by++) for (let bx = 0; bx * bw < P.cols; bx++) {
      const mods = [];
      for (let l = by * bh; l < Math.min(P.rows, (by + 1) * bh); l++) for (let c = bx * bw; c < Math.min(P.cols, (bx + 1) * bw); c++) if (cel.has(k(c, l))) mods.push(k(c, l));
      if (mods.length) grupos.push({ bx, by, mods });
    }
    const nota = grupos.length * 100 + (alturaPreferida ? Math.abs(bh - alturaPreferida) : Math.abs(bw - bh));
    if (!melhor || nota < melhor.nota) melhor = { nota, grupos, bw, bh };
  }
  return melhor || { grupos: [], bw: 1, bh: 1 };
}
const centroide = mods => { const p = mods.map(centro); return [p.reduce((s, q) => s + q[0], 0) / p.length, p.reduce((s, q) => s + q[1], 0) / p.length]; };
function redistribuir() {
  const m = M(), rc = RECEIVINGS[P.rc];
  const direto = P.ligacao === 'direto';
  // Direto: sempre 2 fileiras (ex.: 12 modulos = 2x6). As da borda ficam menores sozinhas (2x4...)
  const fileiras = Math.min(2, P.modsRC), larg = Math.ceil(P.modsRC / fileiras);
  const r = direto ? blocos(P.modsRC, null, 0, [larg, fileiras])
    : blocos(P.modsRC, (bw, bh) => bh <= rc.jh && bw * bh * m.pxL * m.pxA <= rc.pxL * rc.pxA);
  P.rcs = r.grupos.map(g => ({ ...g, pos: centroide(g.mods) }));
  // Fontes no mesmo desenho das receivings quando o numero de modulos bate
  const f = direto ? blocos(P.modsFonte, null, 0, [Math.ceil(P.modsFonte / Math.min(2, P.modsFonte)), Math.min(2, P.modsFonte)]) : blocos(P.modsFonte);
  P.fontes = f.grupos.map(g => { const c = centroide(g.mods); return { ...g, pos: [c[0], c[1] + m.mmA * .55] }; });   // um pouco abaixo da receiving
  salvar();
}

// ---------------- Calculo dos cabos ----------------
const ordemSerpente = lista => {
  const colunas = [...new Set(lista.map(g => g.bx))].sort((a, b) => a - b);
  return colunas.flatMap((bx, i) => lista.filter(g => g.bx === bx).sort((a, b) => i % 2 ? b.pos[1] - a.pos[1] : a.pos[1] - b.pos[1]));
};
function calcular() {
  const m = M(), rcM = RECEIVINGS[P.rc], cel = new Set(celulas());
  if (!P.rcs || !P.fontes) redistribuir();
  // descarta o que saiu da parede
  for (const g of [...P.rcs, ...P.fontes]) g.mods = g.mods.filter(x => cel.has(x));
  const soltos = celulas().filter(x => !P.rcs.some(g => g.mods.includes(x)));
  const semFonte = celulas().filter(x => !P.fontes.some(g => g.mods.includes(x)));
  const alertas = [];
  if (soltos.length) alertas.push(`${soltos.length} módulo(s) sem receiving`);
  if (semFonte.length) alertas.push(`${semFonte.length} módulo(s) sem fonte`);
  // Receivings: cada fileira continua do grupo vira uma corrente (JH)
  const flats = { 250: 0, 400: 0, 800: 0, longo: 0 };
  // i = posicao fixa na lista (para escolher/arrastar); num = numero mostrado (RC1, RC2...)
  const vivos = lista => lista.map((g, i) => ({ g, i })).filter(x => x.g.mods.length);
  const rcs = vivos(P.rcs).map(({ g, i }, num) => {
    const linhas = new Map();
    for (const x of g.mods) { const [c, l] = cl(x); if (!linhas.has(l)) linhas.set(l, []); linhas.get(l).push(c); }
    const correntes = [];
    if (P.ligacao === 'direto') {
      // 1a fileira JH1-JH6 da esquerda para a direita, 2a fileira JH7-JH12
      for (const x of [...g.mods].sort((a, b) => { const [ca, la] = cl(a), [cb, lb] = cl(b); return la - lb || ca - cb; })) correntes.push([x]);
    } else for (const [l, cs] of [...linhas].sort((a, b) => a[0] - b[0])) {
      cs.sort((a, b) => a - b);
      let seg = [cs[0]];
      const fecha = () => {
        const ini = dist(centro(k(seg[0], l)), g.pos) <= dist(centro(k(seg[seg.length - 1], l)), g.pos) ? seg : [...seg].reverse();
        correntes.push(ini.map(c => k(c, l)));
      };
      for (const c of cs.slice(1)) { if (c === seg[seg.length - 1] + 1) seg.push(c); else { fecha(); seg = [c]; } }
      fecha();
    }
    const cabos = correntes.map((ch, j) => {
      const d = distFlat(ch[0], g.pos), f = FLATS.find(x => x >= d) || 'longo';
      flats[f]++; if (P.ligacao !== 'direto') flats[250] += ch.length - 1;
      return { mods: ch, primeiro: f, jh: j + 1 };
    });
    const px = g.mods.length * m.pxL * m.pxA;
    if (cabos.length > rcM.jh) alertas.push(`RC${num + 1}: ${cabos.length} saídas usadas, a ${P.rc} tem ${rcM.jh} JH`);
    if (px > rcM.pxL * rcM.pxA) alertas.push(`RC${num + 1}: ${n(px)} px passa de ${rcM.pxL}×${rcM.pxA}`);
    return { ...g, i, num, cabos, px };
  });
  if (flats.longo) alertas.push(`${flats.longo} flat(s) precisariam de mais de 80 cm: aproxime a receiving`);
  // Fontes: cada cabo DC tem 2 pontas (2 modulos vizinhos); a fonte tem ate 6 cabos
  const dc = { '55 cm': 0, '1,5 m': 0, longo: 0 };
  const fontes = vivos(P.fontes).map(({ g, i }, num) => {
    const ord = [...g.mods].sort((a, b) => { const [ca, la] = cl(a), [cb, lb] = cl(b); return la - lb || ca - cb; });
    const cabos = [];
    for (let j = 0; j < ord.length; j += 2) {
      const par = ord.slice(j, j + 2);
      const d = Math.max(...par.map(x => dist(centro(x), g.pos))) / FOLGA, t = DC.find(([mm]) => mm >= d), tipo = t ? t[1] : 'longo';
      dc[tipo]++; cabos.push({ mods: par, tipo });
    }
    if (g.mods.length > P.modsFonte) alertas.push(`F${num + 1}: ${g.mods.length} módulos (limite ${P.modsFonte})`);
    if (cabos.length > 6) alertas.push(`F${num + 1}: ${cabos.length} cabos DC (a fonte tem 6 saídas)`);
    return { ...g, i, num, cabos };
  });
  if (dc.longo) alertas.push(`${dc.longo} cabo(s) DC passariam de 1,5 m: aproxime a fonte`);
  // Rede: receivings em serpentina, dividida por portas de 650 mil px
  const ordRc = ordemSerpente(rcs), total = rcs.reduce((s, r) => s + r.px, 0);
  const nPortas = Math.max(1, Math.ceil(total / PORTA)), alvo = total / nPortas;
  const portas = [[]]; let soma = 0;
  for (const r of ordRc) {
    if (portas[portas.length - 1].length && (soma + r.px > PORTA || (soma >= alvo && portas.length < nPortas))) { portas.push([]); soma = 0; }
    portas[portas.length - 1].push(r); soma += r.px;
  }
  let patchLongo = 0, patches = 0;
  for (const p of portas) for (let j = 1; j < p.length; j++) { patches++; if (dist(p[j - 1].pos, p[j].pos) / FOLGA > PATCH) patchLongo++; }
  // Energia AC: fontes em serpentina, limite por disjuntor
  const ordF = ordemSerpente(fontes), iF = W_FONTE / (V * FP);
  const porCirc = Math.max(1, Math.min(P.fontesCirc, Math.floor(P.disj * 0.8 / iF)));
  const circuitos = []; for (let j = 0; j < ordF.length; j += porCirc) circuitos.push(ordF.slice(j, j + porCirc));
  const ac = { '1 m': 0, maior: [] };
  for (const c of circuitos) for (let j = 1; j < c.length; j++) { const d = dist(c[j - 1].pos, c[j].pos) / FOLGA; if (d <= JUMPER_AC) ac['1 m']++; else ac.maior.push(Math.ceil(d / 500) * 0.5); }
  // Processadora: a menor do catalogo que da conta
  const procs = (window.Simulador?._cat()?.procs || []).filter(p => p.ativo);
  const xs = celulas().map(cl), largPx = xs.length ? (Math.max(...xs.map(x => x[0])) - Math.min(...xs.map(x => x[0])) + 1) * m.pxL : 0;
  const altPx = xs.length ? (Math.max(...xs.map(x => x[1])) - Math.min(...xs.map(x => x[1])) + 1) * m.pxA : 0;
  const proc = procs.find(p => portas.length <= p.portas && total <= p.total * 1e6 && (!p.maxL || largPx <= p.maxL) && (!p.maxA || altPx <= p.maxA));
  if (!proc) alertas.push('Nenhuma processadora do catálogo dá conta');
  const wMax = fontes.length * W_FONTE;
  return { m, rcs, fontes, soltos, semFonte, flats, dc, portas, patches, patchLongo, circuitos, ac, porCirc, proc, total, largPx, altPx, wMax, alertas };
}

// ---------------- Desenho ----------------
const camadas = { rc: true, flat: true, fonte: false, dc: false, ac: false, rede: true };
let ferramenta = 'modulos', selecao = null, ultimo = null;
const COR_FLAT = { 250: '#3DDC97', 400: '#FFC145', 800: '#FF9F5A', longo: '#FF4D5E' };
const COR_DC = { '55 cm': '#6EA8FF', '1,5 m': '#C77DFF', longo: '#FF4D5E' };
function desenhar() {
  const r = ultimo = calcular(), m = r.m, W = P.cols * m.mmL, H = P.rows * m.mmA, cel = new Set(celulas());
  const grupoRC = new Map(); r.rcs.forEach(g => g.mods.forEach(x => grupoRC.set(x, g.i)));
  const grupoF = new Map(); r.fontes.forEach(g => g.mods.forEach(x => grupoF.set(x, g.i)));
  const porFonte = ferramenta === 'fonte' || (camadas.fonte && !camadas.rc);
  const pad = 140, esp = Math.max(W, H) / 220;
  let s = `<svg viewBox="${-pad} ${-pad} ${W + pad * 2} ${H + pad * 2}" class="pj-svg pj-${ferramenta}" preserveAspectRatio="xMidYMid meet">`;
  // grade e modulos
  for (let l = 0; l < P.rows; l++) for (let c = 0; c < P.cols; c++) {
    const x = c * m.mmL, y = l * m.mmA, key = k(c, l), tem = cel.has(key);
    const gi = porFonte ? grupoF.get(key) : grupoRC.get(key);
    const sel = selecao && (selecao.tipo === 'rc' ? grupoRC : grupoF).get(key) === selecao.i && ((selecao.tipo === 'rc') !== porFonte);
    s += tem
      ? `<rect data-cel="${key}" x="${x + 4}" y="${y + 4}" width="${m.mmL - 8}" height="${m.mmA - 8}" rx="6" fill="${gi === undefined ? '#A9AFAF' : cor(gi)}" fill-opacity="${sel ? .38 : .17}" stroke="${gi === undefined ? '#FF4D5E' : cor(gi)}" stroke-opacity=".6" stroke-width="${esp * .5}"><title>Coluna ${c + 1}, linha ${l + 1}</title></rect>`
      : `<rect data-cel="${key}" class="pj-vaga" x="${x + 4}" y="${y + 4}" width="${m.mmL - 8}" height="${m.mmA - 8}" rx="6" fill="transparent" stroke="#A9AFAF" stroke-opacity=".14" stroke-dasharray="${esp * 2} ${esp * 2}" stroke-width="${esp * .4}"/>`;
  }
  // reguas
  s += `<text x="${W / 2}" y="${-pad / 2.2}" class="pj-regua" font-size="${esp * 7}">${n(W / 1000, 2)} m · ${r.largPx} px</text>`;
  s += `<text x="${-pad / 2.2}" y="${H / 2}" class="pj-regua" font-size="${esp * 7}" transform="rotate(-90 ${-pad / 2.2} ${H / 2})">${n(H / 1000, 2)} m · ${r.altPx} px</text>`;
  const linha = (a, b, c2, w, extra = '') => `<line x1="${a[0]}" y1="${a[1]}" x2="${b[0]}" y2="${b[1]}" stroke="${c2}" stroke-width="${w}" stroke-linecap="round" ${extra}/>`;
  const rotulo = (p, txt, c2, tam, forma = 'circle', dados = '') => (forma === 'circle'
    ? `<circle cx="${p[0]}" cy="${p[1]}" r="${tam}" fill="${c2}" ${dados}/>`
    : `<rect x="${p[0] - tam * 1.5}" y="${p[1] - tam * .85}" width="${tam * 3}" height="${tam * 1.7}" rx="${tam * .35}" fill="${c2}" ${dados}/>`) +
    `<text x="${p[0]}" y="${p[1]}" class="pj-rot" font-size="${tam * .95}" pointer-events="none">${txt}</text>`;
  // DC
  if (camadas.dc) for (const f of r.fontes) for (const cb of f.cabos) {
    // cabo de 2 pontas: da fonte ate a divisao, e dali para os 2 modulos
    const ps = cb.mods.map(centro), meio = [(f.pos[0] + ps.reduce((a, p) => a + p[0], 0) / ps.length) / 2, (f.pos[1] + ps.reduce((a, p) => a + p[1], 0) / ps.length) / 2];
    s += linha(f.pos, meio, COR_DC[cb.tipo], esp * 1.1, 'opacity=".9"') + ps.map(p => linha(meio, p, COR_DC[cb.tipo], esp * .7, 'opacity=".85"')).join('');
  }
  // flats
  if (camadas.flat) for (const g of r.rcs) for (const cb of g.cabos) {
    s += linha(g.pos, centro(cb.mods[0]), COR_FLAT[cb.primeiro], esp * 1.1);
    for (let j = 1; j < cb.mods.length; j++) s += linha(centro(cb.mods[j - 1]), centro(cb.mods[j]), COR_FLAT[250], esp * .7, `stroke-dasharray="${esp * 3} ${esp * 2}"`);
    cb.mods.forEach((x, j) => { const p = centro(x); s += `<text x="${p[0] - m.mmL * .3}" y="${p[1] - m.mmA * .26}" class="pj-jh" font-size="${esp * 5}">JH${cb.jh}${j ? '.' + (j + 1) : ''}</text>`; });
  }
  // AC
  if (camadas.ac) r.circuitos.forEach((c, ci) => {
    const d = c.map((f, j) => `${j ? 'L' : 'M'}${f.pos[0]} ${f.pos[1]}`).join(' ');
    s += `<path d="${d}" fill="none" stroke="#FFC145" stroke-width="${esp * 1.4}" stroke-dasharray="${esp * 5} ${esp * 3}" class="sim-fio"/>`;
    s += rotulo([c[0].pos[0] - esp * 14, c[0].pos[1] - esp * 14], `C${ci + 1}`, '#FFC145', esp * 7);
  });
  // rede
  if (camadas.rede) r.portas.forEach((p, pi) => {
    if (!p.length) return;
    const d = p.map((g, j) => `${j ? 'L' : 'M'}${g.pos[0]} ${g.pos[1]}`).join(' ');
    s += `<path d="${d}" fill="none" stroke="${cor(pi + 2)}" stroke-width="${esp * 1.6}" class="sim-fio"/>`;
    s += rotulo([p[0].pos[0] + esp * 15, p[0].pos[1] - esp * 15], pi + 1, cor(pi + 2), esp * 7);
  });
  // marcadores
  if (camadas.fonte || ferramenta === 'fonte') for (const f of r.fontes) {
    const sel = selecao?.tipo === 'fonte' && selecao.i === f.i;
    s += `<g class="pj-marca ${sel ? 'sel' : ''}">${rotulo(f.pos, `F${f.num + 1}`, sel ? '#fff' : cor(f.i), esp * 6, 'rect', `data-fonte="${f.i}" stroke="#101720" stroke-width="${esp}"`)}</g>`;
  }
  if (camadas.rc || ferramenta === 'rc') for (const g of r.rcs) {
    const sel = selecao?.tipo === 'rc' && selecao.i === g.i;
    s += `<g class="pj-marca ${sel ? 'sel' : ''}">${rotulo(g.pos, `RC${g.num + 1}`, sel ? '#fff' : cor(g.i), esp * 6.5, 'rect', `data-rc="${g.i}" stroke="#101720" stroke-width="${esp}"`)}</g>`;
  }
  s += '</svg>';
  $('#pj-desenho').innerHTML = s;
  $('#pj-cols').textContent = P.cols; $('#pj-rows').textContent = P.rows;
  resumo(r);
}

function resumo(r) {
  const m = r.m, N = celulas().length;
  const cart = (rot, val, sub, cls = '') => `<div class="card sim-num-card ${cls}"><small>${rot}</small><b>${val}</b><span>${sub}</span></div>`;
  $('#pj-numeros').innerHTML =
    cart('Painel', `${N} módulos`, `${r.largPx} × ${r.altPx} px · ${n(N * m.mmL * m.mmA / 1e6, 2)} m²`) +
    cart('Receivings', `${r.rcs.length} × ${P.rc}`, `${P.modsRC} módulos cada · flats ${P.ligacao === 'direto' ? 'diretos' : 'em cascata'}`) +
    cart('Fontes', `${r.fontes.length}`, `até ${P.modsFonte} módulos · ${n(r.wMax / 1000, 2)} kW máx.`, 'laranja') +
    cart('Processadora', r.proc ? r.proc.nome : '—', `${r.portas.length} porta(s) · ${n(r.total / 1e6, 2)} mi px`) +
    cart('Circuitos', `${r.circuitos.length} × ${P.disj}A`, `até ${r.porCirc} fontes por circuito`) +
    cart('Flats', `${r.flats[250] + r.flats[400] + r.flats[800]}`, `25 cm: ${r.flats[250]} · 40 cm: ${r.flats[400]} · 80 cm: ${r.flats[800]}`);
  $('#pj-alertas').innerHTML = r.alertas.length ? r.alertas.map(a => `<li><i class="ponto warn"></i>${esc(a)}</li>`).join('') : '<li><i class="ponto ok"></i>Tudo dentro do limite.</li>';
  const mat = [
    [M().nome, `${N} un`], [`Receiving ${P.rc}`, `${r.rcs.length} un`], ['Fonte DS-DP320F1-5V/N (5V 40A)', `${r.fontes.length} un`],
    ['Cabo flat 25 cm', `${r.flats[250]} un`], ['Cabo flat 40 cm', `${r.flats[400]} un`], ['Cabo flat 80 cm', `${r.flats[800]} un`],
    ['Cabo DC 2 pontas 55 cm', `${r.dc['55 cm']} un`], ['Cabo DC 2 pontas 1,5 m', `${r.dc['1,5 m']} un`],
    ['Cabo de energia da receiving', `${r.rcs.length} un`],
    ['Cabo AC entre fontes (1 m)', `${r.ac['1 m']} un`], ...(r.ac.maior.length ? [['Cabo AC entre fontes (maior)', r.ac.maior.map(x => n(x, 1) + ' m').join(', ')]] : []),
    ['Chegada de energia 220V', `${r.circuitos.length} (disjuntor ${P.disj}A)`],
    ['Patch cord entre receivings (1,5 m)', `${r.patches} un${r.patchLongo ? ` (${r.patchLongo} precisam ser maiores)` : ''}`],
    ['Cabo de rede da processadora', `${r.portas.length} un`], ['Processadora', r.proc ? r.proc.nome : 'nenhuma cabe'],
  ];
  $('#pj-material').innerHTML = mat.map(([a, b]) => `<li>${esc(a)}<small>${esc(b)}</small></li>`).join('');
  const sel = selecao && (selecao.tipo === 'rc' ? r.rcs : r.fontes).find(g => g.i === selecao.i);
  const nome = selecao?.tipo === 'rc' ? 'receiving' : 'fonte';
  let h = '';
  if (P.travado && !sel) h = `<span class="tag ok">Travado</span> A distribuição está fixa: mudar a parede não embaralha mais. Clique em <b>Editar</b> para mexer.`;
  else if (ferramenta === 'modulos' && P.travado) h = '';
  else if (ferramenta === 'modulos') h = 'Clique ou arraste nas vagas para colocar e tirar módulos. Dá para fazer fileiras de tamanhos diferentes.';
  else if (!sel) h = `Clique numa ${ferramenta === 'rc' ? 'receiving' : 'fonte'} (ou num módulo dela) para escolher. Arraste o marcador para mudar o lugar.`;
  else if (selecao.tipo === 'rc') h = `<b>RC${sel.num + 1}</b> · ${sel.mods.length} módulos · ${sel.cabos.length} de ${RECEIVINGS[P.rc].jh} JH · ${n(sel.px)} px<br><small>${sel.cabos.map(c => `JH${c.jh}: flat ${c.primeiro === 'longo' ? '> 80 cm' : c.primeiro / 10 + ' cm'}${c.mods.length > 1 ? ` (+${c.mods.length - 1} em cascata)` : ''}`).join(' · ')}</small>`;
  else h = `<b>F${sel.num + 1}</b> · ${sel.mods.length} de ${P.modsFonte} módulos · ${sel.cabos.length} de 6 cabos DC<br><small>${sel.cabos.filter(c => c.tipo === '55 cm').length}× 55 cm · ${sel.cabos.filter(c => c.tipo === '1,5 m').length}× 1,5 m${sel.cabos.some(c => c.tipo === 'longo') ? ' · ' + sel.cabos.filter(c => c.tipo === 'longo').length + '× longo demais' : ''} (cada cabo com 2 pontas)</small>`;
  if (P.travado && sel) h = '<span class="tag ok">Travado</span> ' + h;
  if (pincel && sel) h += `<div class="sim-caixa dica">Clique ou arraste nos módulos que vão para a <b>${selecao.tipo === 'rc' ? 'RC' : 'F'}${sel.num + 1}</b>. Quando terminar, clique em <b>OK</b>.</div>`;
  const bt = [];
  if (P.travado) bt.push('<button class="btn" data-pj="editar">Editar</button>');
  else {
    if (sel && !pincel) bt.push(`<button class="btn" data-pj="pincel">Passar módulos para esta ${nome}</button>`);
    if (ferramenta !== 'modulos') bt.push(`<button class="btn" data-pj="nova">Nova ${ferramenta === 'rc' ? 'receiving' : 'fonte'}</button>`);
    bt.push('<button class="btn primario" data-pj="ok">OK</button>');
  }
  $('#pj-sel').innerHTML = h + `<div class="botoes">${bt.join('')}</div>`;
}

// ---------------- Interacao ----------------
function ptSvg(e) { const svg = $('#pj-desenho svg'), p = svg.createSVGPoint(); p.x = e.clientX; p.y = e.clientY; return p.matrixTransform(svg.getScreenCTM().inverse()); }
let arraste = null, pintura = null, pincel = false;
// Parede mudou: refaz a distribuicao, a nao ser que esteja travada
function mudouParede() { if (!P.travado) { P.rcs = null; P.fontes = null; } selecao = null; pincel = false; salvar(); desenhar(); }
function ligar() {
  const area = $('#pj-desenho');
  area.addEventListener('pointerdown', e => {
    const rcEl = e.target.closest('[data-rc]'), fEl = e.target.closest('[data-fonte]'), celEl = e.target.closest('[data-cel]');
    if (rcEl || fEl) {
      const tipo = rcEl ? 'rc' : 'fonte', i = +(rcEl || fEl).dataset[rcEl ? 'rc' : 'fonte'];
      if (!selecao || selecao.tipo !== tipo || selecao.i !== i) pincel = false;
      selecao = { tipo, i }; e.preventDefault();
      if (!P.travado) { arraste = { tipo, i }; area.setPointerCapture(e.pointerId); }
      desenhar(); return;
    }
    if (!celEl) { selecao = null; pincel = false; desenhar(); return; }
    const key = celEl.dataset.cel; e.preventDefault();
    if (ferramenta === 'modulos') {
      if (P.travado) return window.toast?.('Está travado: clique em Editar para mexer na parede.', 'warn');
      pintura = celulas().includes(key) ? 'tirar' : 'por'; aplicarPintura(key); return;
    }
    if (pincel && selecao?.tipo === ferramenta && !P.travado) { pintura = 'grupo'; passarPara(key); return; }
    // Sem pincel: clicar no modulo so escolhe a receiving/fonte dele (nao muda nada)
    const lista = ferramenta === 'rc' ? P.rcs : P.fontes, dono = lista.findIndex(g => g.mods.includes(key));
    selecao = dono >= 0 ? { tipo: ferramenta, i: dono } : null; pincel = false; desenhar();
  });
  area.addEventListener('pointermove', e => {
    if (arraste) {
      const p = ptSvg(e), lista = arraste.tipo === 'rc' ? P.rcs : P.fontes;
      lista[arraste.i].pos = [Math.round(p.x / 10) * 10, Math.round(p.y / 10) * 10]; desenhar(); return;
    }
    if (!pintura) return;
    const el = document.elementFromPoint(e.clientX, e.clientY)?.closest('[data-cel]'); if (!el) return;
    if (pintura === 'grupo') passarPara(el.dataset.cel); else aplicarPintura(el.dataset.cel);
  });
  window.addEventListener('pointerup', () => { if (arraste || pintura) { arraste = null; const p = pintura; pintura = null; salvar(); if (p === 'por' || p === 'tirar') mudouParede(); } });
  $('#pj-sel').addEventListener('click', e => {
    const a = e.target.closest('[data-pj]')?.dataset.pj; if (!a) return;
    if (a === 'pincel') pincel = true;
    if (a === 'ok') { pincel = false; selecao = null; P.travado = true; salvar(); window.toast?.('Distribuição travada.', 'ok'); }
    if (a === 'editar') { P.travado = false; salvar(); }
    if (a === 'nova') {
      const lista = ferramenta === 'rc' ? P.rcs : P.fontes, m = M();
      lista.push({ bx: 999, by: 0, mods: [], pos: [P.cols * m.mmL / 2, P.rows * m.mmA / 2] });
      selecao = { tipo: ferramenta, i: lista.length - 1 }; pincel = true; salvar();
      window.toast?.('Clique nos módulos da nova ' + (ferramenta === 'rc' ? 'receiving' : 'fonte') + ' e arraste o marcador para o lugar.', 'info');
    }
    desenhar();
  });
  $$('#pj-ferramenta button').forEach(b => b.addEventListener('click', () => {
    ferramenta = b.dataset.f; selecao = null; pincel = false; $$('#pj-ferramenta button').forEach(x => x.classList.toggle('ativo', x === b));
    if (ferramenta === 'fonte') camadas.fonte = true; if (ferramenta === 'rc') camadas.rc = true; marcarCamadas(); desenhar();
  }));
  $$('#pj-camadas button').forEach(b => b.addEventListener('click', () => { camadas[b.dataset.c] = !camadas[b.dataset.c]; marcarCamadas(); desenhar(); }));
  const f = $('#pj-form');
  f.addEventListener('change', () => {
    if (P.travado && !confirm('A distribuição está travada. Mudar essa opção refaz receivings e fontes. Continuar?')) { preencherForm(); return; }
    if (f.modelo.value !== P.modelo) { const mm = MODULOS[f.modelo.value]; f.ligacao.value = mm.ligacao; f.modsRC.value = mm.modsRC; f.modsFonte.value = mm.modsFonte; }
    P.modelo = f.modelo.value; P.ligacao = f.ligacao.value; P.rc = f.rc.value; P.modsRC = Math.max(1, +f.modsRC.value || 6); P.modsFonte = Math.max(1, +f.modsFonte.value || 6);
    P.fontesCirc = Math.max(1, +f.fontesCirc.value || 8); P.disj = +f.disj.value; P.travado = false; mudouParede();
  });
  const podeMexer = () => { if (P.travado) { window.toast?.('Está travado: clique em Editar para mexer na parede.', 'warn'); return false; } return true; };
  $$('[data-pjpasso]').forEach(b => b.addEventListener('click', () => {
    if (!podeMexer()) return;
    const q = b.dataset.pjpasso, v = Math.min(60, Math.max(1, P[q] + +b.dataset.d)), cresceu = v > P[q];
    const velho = P[q]; P[q] = v;
    if (cresceu) { // a parede cresce junto com a grade
      for (let l = 0; l < P.rows; l++) for (let c = 0; c < P.cols; c++) if ((q === 'cols' ? c >= velho : l >= velho) && !celulas().includes(k(c, l))) P.cel.push(k(c, l));
    } else P.cel = celulas().filter(x => { const [c, l] = cl(x); return c < P.cols && l < P.rows; });
    mudouParede();
  }));
  $('#pj-encher').addEventListener('click', () => { if (podeMexer()) { P.cel = null; mudouParede(); } });
  $('#pj-limpar').addEventListener('click', () => { if (podeMexer()) { P.cel = []; mudouParede(); } });
  $('#pj-auto').addEventListener('click', () => {
    if (P.travado && !confirm('Refazer a distribuição automática? Seus ajustes de receivings e fontes serão perdidos.')) return;
    P.travado = false; P.rcs = null; P.fontes = null; selecao = null; pincel = false; salvar(); desenhar(); window.toast?.('Receivings e fontes redistribuídas.', 'ok');
  });
}
function aplicarPintura(key) {
  const tem = celulas().includes(key);
  if (pintura === 'por' && !tem) P.cel.push(key); else if (pintura === 'tirar' && tem) P.cel = P.cel.filter(x => x !== key); else return;
  desenharRapido();
}
function passarPara(key) {
  if (!celulas().includes(key)) return;
  const lista = selecao.tipo === 'rc' ? P.rcs : P.fontes;
  if (lista[selecao.i].mods.includes(key)) return;
  for (const g of lista) g.mods = g.mods.filter(x => x !== key);
  lista[selecao.i].mods.push(key); desenhar();
}// Durante a pintura so redesenha os modulos (sem recalcular receivings)
function desenharRapido() { P.rcs = P.rcs?.map(g => ({ ...g, mods: g.mods.filter(x => P.cel.includes(x)) })) || null; desenhar(); }
function marcarCamadas() { $$('#pj-camadas button').forEach(b => b.classList.toggle('ativo', !!camadas[b.dataset.c])); }
function preencherForm() {
  const f = $('#pj-form');
  f.modelo.value = P.modelo; f.ligacao.value = P.ligacao; f.rc.value = P.rc; f.modsRC.value = P.modsRC; f.modsFonte.value = P.modsFonte; f.fontesCirc.value = P.fontesCirc; f.disj.value = P.disj;
  $('#pj-cols').textContent = P.cols; $('#pj-rows').textContent = P.rows;
}
let pronto = false;
window.Projeto = {
  abrir() { if (!pronto) { ligar(); marcarCamadas(); pronto = true; } preencherForm(); desenhar(); },
  _estado: () => P, _calc: calcular,
};
})();