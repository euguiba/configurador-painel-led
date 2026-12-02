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

const PADRAO = {
  gab: { nome: 'DS-D4025CS-1F (sem flat)', larguraMm: 640, alturaMm: 480, modH: 2, modV: 3, modPxL: 128, modPxA: 64,
         fonteNome: 'DS-DP320F1-5V/N', fonteV: 5, fonteA: 40, fontes: 1, eficiencia: 85, medioPct: 35, pesoKg: 0 },
  procs: [
    { nome: 'VC2', portas: 2, total: 1.3, ativo: true, obs: 'tudo em um' },
    { nome: 'MCTRL300', portas: 2, total: 1.3, ativo: true, obs: 'enviadora, precisa de PC' },
    { nome: 'MCTRL600', portas: 4, total: 2.3, ativo: true, fixo: true, obs: 'enviadora; total limitado pela entrada 1920×1200' },
    { nome: 'VC4', portas: 4, total: 2.6, ativo: true, obs: 'tudo em um (total a confirmar na ficha)' },
    { nome: 'VC10', portas: 10, total: 6.5, ativo: true, maxL: 10240, maxA: 8192, obs: 'tudo em um' },
    { nome: 'VX1000', portas: 10, total: 6.5, ativo: true, maxL: 10240, maxA: 8192, obs: 'tudo em um' },
    { nome: 'H2', portas: 32, total: 20.8, ativo: true, obs: '2 placas 16×RJ45' },
    { nome: 'H5', portas: 48, total: 31.2, ativo: true, obs: '3 placas 16×RJ45' },
  ],
};
let cat = carregar();
function carregar() {
  try { const c = JSON.parse(localStorage.getItem('arm-catalogo')); if (c?.gab && c?.procs) return { gab: { ...PADRAO.gab, ...c.gab }, procs: c.procs }; } catch { }
  return structuredClone(PADRAO);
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

function avaliar(p, cols, rows, g, hz, bits) {
  const porPorta = Math.floor(capPorta(hz, bits) / g.px);
  const N = cols * rows, pxL = cols * g.pxL, pxA = rows * g.pxA;
  const portas = porPorta ? Math.ceil(N / porPorta) : Infinity;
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
  const ativos = cat.procs.filter(p => p.ativo);
  const aval = ativos.map(p => avaliar(p, cols, rows, g, hz, bits));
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
  }
  // Rede: caminho em serpentina por colunas, porPorta gabinetes por cabo
  const porPorta = Math.floor(capPorta(hz, bits) / g.px);
  const ordem = [];
  for (let c = 0; c < cols; c++) for (let i = 0; i < rows; i++) ordem.push([c, c % 2 ? rows - 1 - i : i]);
  const portaDe = ordem.map((_, i) => porPorta ? Math.floor(i / porPorta) : 0);
  const portasUsadas = porPorta ? Math.ceil(N / porPorta) : 0;
  // Energia: dimensiona pelo maximo da fonte (o brilho pode subir depois)
  const iGab = g.entrada / (TENSAO * FP);
  const porCircuito = Math.max(1, Math.floor(f.disj * USO_DISJ / iGab));
  const porCorrente = Math.max(1, Math.min(porCircuito, Math.floor(LIMITE_C13 * USO_DISJ / iGab)));
  const circuitoDe = ordem.map((_, i) => Math.floor(i / porCircuito));
  const circuitos = Math.ceil(N / porCircuito);
  let correntes = 0; const correnteDe = [];
  for (let c = 0; c < circuitos; c++) { const qtd = Math.min(porCircuito, N - c * porCircuito); for (let k = 0; k < qtd; k++) correnteDe.push(correntes + Math.floor(k / porCorrente)); correntes += Math.ceil(qtd / porCorrente); }
  const pMax = N * g.entrada * brilho, pMed = pMax * g.medioPct / 100, pDim = N * g.entrada;
  return { g, cols, rows, N, hz, bits, brilho, aviso, aval, esc: esc1, sugestao, porPorta, ordem, portaDe, portasUsadas,
           iGab, porCircuito, porCorrente, circuitos, circuitoDe, correntes, correnteDe, pMax, pMed, pDim,
           iTotal: pDim / (TENSAO * FP), rede: f.rede, disj: +f.disj,
           pxL: cols * g.pxL, pxA: rows * g.pxA, mL: cols * g.larguraMm / 1000, mA: rows * g.alturaMm / 1000 };
}

// ---------------- Desenho ----------------
let camada = 'rede';
function desenhar(r) {
  const W = 64, H = 48, g = r.g, larg = r.cols * W, alt = r.rows * H;
  const grupo = camada === 'rede' ? r.portaDe : r.correnteDe;
  const cor = i => CORES[grupo[i] % CORES.length];
  const pos = new Map(r.ordem.map((o, i) => [o.join(), i]));
  let s = `<svg viewBox="-6 -6 ${larg + 12} ${alt + 12}" class="sim-svg" preserveAspectRatio="xMidYMid meet">`;
  for (let c = 0; c < r.cols; c++) for (let l = 0; l < r.rows; l++) {
    const i = pos.get(`${c},${l}`), x = c * W, y = l * H;
    s += `<g><rect x="${x + 1}" y="${y + 1}" width="${W - 2}" height="${H - 2}" rx="2" fill="${cor(i)}" fill-opacity=".16" stroke="${cor(i)}" stroke-opacity=".55" stroke-width=".8"/>`;
    for (let m = 1; m < g.modH; m++) s += `<line x1="${x + m * W / g.modH}" y1="${y + 3}" x2="${x + m * W / g.modH}" y2="${y + H - 3}" stroke="#A9AFAF" stroke-opacity=".14" stroke-width=".5"/>`;
    for (let m = 1; m < g.modV; m++) s += `<line x1="${x + 3}" y1="${y + m * H / g.modV}" x2="${x + W - 3}" y2="${y + m * H / g.modV}" stroke="#A9AFAF" stroke-opacity=".14" stroke-width=".5"/>`;
    s += '</g>';
  }
  // Caminho de cada grupo (porta de rede ou corrente de energia)
  const grupos = new Map();
  r.ordem.forEach((o, i) => { const k = grupo[i]; if (!grupos.has(k)) grupos.set(k, []); grupos.get(k).push(o); });
  const raio = Math.max(5, Math.min(9, larg / 60));
  for (const [k, pts] of grupos) {
    const c = CORES[k % CORES.length];
    const d = pts.map(([cx, cy], j) => `${j ? 'L' : 'M'}${cx * W + W / 2} ${cy * H + H / 2}`).join(' ');
    s += `<path d="${d}" fill="none" stroke="${c}" stroke-width="2" stroke-linejoin="round" class="sim-fio"/>`;
    const [x0, y0] = pts[0];
    s += `<circle cx="${x0 * W + W / 2}" cy="${y0 * H + H / 2}" r="${raio}" fill="${c}"/><text x="${x0 * W + W / 2}" y="${y0 * H + H / 2}" class="sim-num" font-size="${raio * 1.1}">${camada === 'rede' ? k + 1 : 'C' + (r.circuitoDe[r.ordem.findIndex(o => o === pts[0])] + 1)}</text>`;
  }
  s += '</svg>';
  $('#sim-desenho').innerHTML = s;
  $('#sim-legenda').innerHTML = camada === 'rede'
    ? `Cada cor é um cabo saindo de uma porta da processadora (até ${r.porPorta} gabinetes por cabo). O número marca o primeiro gabinete.`
    : `Cada cor é uma corrente de cabos de força (até ${r.porCorrente} gabinetes, limite de ${LIMITE_C13}A do C13). C1, C2… = disjuntor.`;
}

// ---------------- Tela ----------------
const form = () => $('#sim-form');
let modo = 'medida', ultimo = null;
function lerForm() { return { ...Object.fromEntries(new FormData(form())), modo }; }
function atualizar() {
  const r = ultimo = calcular(lerForm());
  const g = r.g;
  $('#sim-gab-nome').textContent = g.nome;
  $('#sim-ajuste').innerHTML = r.aviso ? `<div class="sim-caixa">${r.aviso}</div>` : '';
  // Processadora
  const e = r.esc;
  const estado = !e ? ['nenhuma cabe', 'erro'] : e.uso > 1 ? ['não cabe', 'erro'] : e.uso > 0.85 ? ['no limite', 'warn'] : ['com folga', 'ok'];
  $('#sim-proc-tag').textContent = e ? `${e.p.nome} · ${estado[0]}` : estado[0]; $('#sim-proc-tag').className = 'tag ' + estado[1];
  const linhas = r.aval.map(a => `<li class="${a === e ? 'escolhida' : ''}"><i class="ponto ${a.ok ? (a.uso > 0.85 ? 'warn' : 'ok') : 'erro'}"></i>${esc(a.p.nome)}<small>${a.ok ? `${a.portas}/${a.p.portas} portas · ${n(a.uso * 100)}% usado` : esc(a.motivos[0])}</small></li>`).join('');
  $('#sim-proc').innerHTML = (e ? `<div class="sim-escolha"><b>${esc(e.p.nome)}</b><span>${esc(e.p.obs || '')}</span>
      <div class="sim-barra"><i style="width:${Math.min(100, e.uso * 100)}%" class="${estado[1]}"></i></div>
      <small>${e.portas} de ${e.p.portas} portas · ${n(r.N * g.px / 1e6, 2)} de ${n(capTotal(e.p, r.hz, r.bits) / 1e6, 2)} mi px a ${r.hz}Hz/${r.bits} bits · ${r.porPorta} gabinetes por cabo</small></div>`
      : `<div class="sim-escolha"><b>Nenhuma processadora do catálogo dá conta</b><span>Baixe a frequência, divida o painel ou ative outra no Catálogo.</span></div>`) +
    (r.sugestao ? `<div class="sim-caixa dica">Dá para usar a <b>${esc(r.sugestao.p.nome)}</b> baixando para <b>${r.sugestao.hz}Hz</b> (${r.sugestao.portas}/${r.sugestao.p.portas} portas, ${n(r.sugestao.uso * 100)}% usado). Teste a imagem antes: frequência baixa pode tremular em câmera.</div>` : '') +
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
  $('#cat-restaurar').addEventListener('click', () => { cat = structuredClone(PADRAO); salvar(); desenharCatalogo(); });
}

// ---------------- Ligacoes ----------------
function ligar() {
  const f = form();
  const salvo = JSON.parse(localStorage.getItem('arm-sim') || 'null');
  if (salvo) { for (const [k, v] of Object.entries(salvo)) if (f.elements[k]) f.elements[k].value = v; if (salvo.modo) modo = salvo.modo; }
  const aplicarModo = () => {
    $$('#sim-modo button').forEach(b => b.classList.toggle('ativo', b.dataset.m === modo));
    f.classList.toggle('modo-gab', modo === 'gabinetes');
  };
  aplicarModo();
  f.addEventListener('input', () => { localStorage.setItem('arm-sim', JSON.stringify(lerForm())); atualizar(); });
  $$('#sim-modo button').forEach(b => b.addEventListener('click', () => {
    if (modo === 'medida' && b.dataset.m === 'gabinetes' && ultimo) { f.elements.cols.value = ultimo.cols; f.elements.rows.value = ultimo.rows; }
    modo = b.dataset.m; aplicarModo(); localStorage.setItem('arm-sim', JSON.stringify(lerForm())); atualizar();
  }));
  $$('#sim-camada button').forEach(b => b.addEventListener('click', () => {
    camada = b.dataset.c; $$('#sim-camada button').forEach(x => x.classList.toggle('ativo', x === b)); desenhar(ultimo);
  }));
  $('#sim-copiar').addEventListener('click', async () => {
    try { await navigator.clipboard.writeText(resumo()); window.toast?.('Resumo copiado.', 'ok'); } catch { window.toast?.('Não consegui copiar.', 'erro'); }
  });
  ligarCatalogo();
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
