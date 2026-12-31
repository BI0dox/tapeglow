// The place for designing a cover: pictures, texts and a pen on the flat sleeve.
import { tr } from './strings.js';
import { drawCover, look, loadPictures, loadImages, canvas, COLORS, FONTS, SIDES, WIDTH, HEIGHT, FRONT, BACK } from './covers.js';
import { address } from './bridge.js';

const $ = id => document.getElementById(id);
const PENS = ['#1c1b38', '#ffffff', '#e2372f', '#ff9f0a', '#ffe45c', '#30b85a', '#2f6fd0', '#5e5ce6', '#e0567f', '#6b4a2b'];
const LONGEST = 1600;
const copy = x => structuredClone(x);

let tape,
    design,
    pictures,
    tool,
    color,
    width,
    selected,
    past,
    future,
    finish,
    drag,
    scale = 1,
    offset = [0, 0],
    paper,
    stale;

export const studio = { isOpen: false, open };

/** Shows the cover and resolves with the new design, null for the original look, or undefined after “Cancel”. */
async function open(info, given) {
    studio.isOpen = true;
    tape = info;
    design = { v: 1, items: [], ink: [], images: {}, ...copy(given || {}) };
    pictures = { images: await loadImages(design) };
    tool = 'move';
    color = PENS[0];
    width = 8;
    selected = -1;
    past = [];
    future = [];
    stale = true;
    $('sname').textContent = tr('designing', tape.title);
    $('studio').classList.remove('off');
    show();
    repaint();
    loadStills();
    $('sdone').focus({ preventScroll: true });
    return new Promise(resolve => (finish = resolve));
}

async function loadStills() {
    const mine = tape,
        found = await loadPictures(tape, { style: 'picture' }, address);
    if (mine !== tape || !studio.isOpen) return;
    Object.assign(pictures, { front: found.front, back: found.back });
    repaint();
}

function close(result) {
    studio.isOpen = false;
    $('studio').classList.add('off');
    document.activeElement?.blur();
    finish(result);
}

/** Without changes by hand, the tape gets its original look back. */
function result() {
    const used = new Set(design.items.map(i => i.image).filter(Boolean));
    const images = Object.fromEntries(Object.entries(design.images).filter(([name]) => used.has(name)));
    const clean = { ...design, images };
    if (!clean.items.length && !clean.ink.length && !clean.style && !clean.color && clean.title === undefined) return null;
    return clean;
}

/* ---------- Undo ---------- */
const snapshot = () => JSON.stringify({ ...design, images: undefined });
function remember() {
    past.push(snapshot());
    if (past.length > 200) past.shift();
    future = [];
}
function step(from, to) {
    if (!from.length || drag) return;
    to.push(snapshot());
    design = { ...JSON.parse(from.pop()), images: design.images };
    selected = Math.min(selected, design.items.length - 1);
    if (tool !== 'move') selected = -1;
    repaint();
    show();
}

/* ---------- Drawing ---------- */
let frame = 0;
function repaint() {
    stale = true;
    if (!frame)
        frame = requestAnimationFrame(() => {
            frame = 0;
            paint();
        });
}

function paint() {
    if (!studio.isOpen) return;
    if (stale) {
        drawCover((paper ??= canvas(1024, HEIGHT)), tape, pictures, design);
        stale = false;
    }
    const box = $('spaper').getBoundingClientRect(),
        ratio = Math.min(2, devicePixelRatio || 1);
    scale = Math.max(0.1, Math.min((box.width - 24) / WIDTH, (box.height - 56) / HEIGHT));
    const w = WIDTH * scale,
        h = HEIGHT * scale,
        x = (box.width - w) / 2,
        y = (box.height - h) / 2 + 12;
    offset = [box.left + x, box.top + y];
    const sheet = $('sheet'),
        marks = $('marks');
    sheet.width = Math.round(w * ratio);
    sheet.height = Math.round(h * ratio);
    Object.assign(sheet.style, { left: x + 'px', top: y + 'px', width: w + 'px', height: h + 'px' });
    const g = sheet.getContext('2d');
    g.imageSmoothingQuality = 'high';
    g.drawImage(paper, 0, 0, WIDTH, HEIGHT, 0, 0, sheet.width, sheet.height);
    // The folds between front, spine and back
    g.strokeStyle = '#ffffff66';
    g.setLineDash([6 * ratio, 6 * ratio]);
    for (const fold of [FRONT, BACK]) {
        g.beginPath();
        g.moveTo(fold * scale * ratio, 0);
        g.lineTo(fold * scale * ratio, sheet.height);
        g.stroke();
    }
    // The frame of the chosen item may reach beyond the sheet
    marks.width = Math.round(box.width * ratio);
    marks.height = Math.round(box.height * ratio);
    Object.assign(marks.style, {
        left: 0,
        top: 0,
        width: box.width + 'px',
        height: box.height + 'px',
        cursor: tool === 'move' ? 'default' : 'crosshair',
    });
    const m = marks.getContext('2d'),
        item = design.items[selected];
    if (item) {
        m.scale(ratio, ratio);
        const c = corners(item).map(([a, b]) => [a * scale + x, b * scale + y]),
            handle = turner(item).map((v, i) => v * scale + [x, y][i]);
        m.strokeStyle = '#fff';
        m.lineWidth = 2;
        m.shadowColor = '#000a';
        m.shadowBlur = 4;
        m.beginPath();
        c.forEach(([a, b], i) => (i ? m.lineTo(a, b) : m.moveTo(a, b)));
        m.closePath();
        m.stroke();
        m.beginPath();
        m.moveTo((c[0][0] + c[1][0]) / 2, (c[0][1] + c[1][1]) / 2);
        m.lineTo(...handle);
        m.stroke();
        for (const p of [...c, handle]) {
            m.fillStyle = p === handle ? '#ffb52e' : '#fff';
            m.beginPath();
            m.arc(...p, 7, 0, 7);
            m.fill();
        }
    }
    [...$('ssides').children].forEach((label, i) => {
        const [from, size] = SIDES[['front', 'spine', 'rear'][i]];
        Object.assign(label.style, {
            left: x + (from + size / 2) * scale + 'px',
            top: y - 24 + 'px',
            transform: 'translateX(-50%)',
        });
    });
}

/* ---------- Items ---------- */
const measure = canvas(1, 1).getContext('2d');
function sizeOf(item) {
    if (item.text == null) return [item.w, item.h];
    measure.font = `${item.size}px ${FONTS[item.font]}`;
    const rows = item.text.split('\n');
    return [Math.max(40, ...rows.map(r => measure.measureText(r).width)), Math.max(1, rows.length) * item.size * 1.1];
}
const rotate = (x, y, a) => [x * Math.cos(a) - y * Math.sin(a), x * Math.sin(a) + y * Math.cos(a)];
function corners(item) {
    const [w, h] = sizeOf(item);
    return [
        [-w, -h],
        [w, -h],
        [w, h],
        [-w, h],
    ]
        .map(([a, b]) => rotate(a / 2, b / 2, item.turn))
        .map(([a, b]) => [a + item.x, b + item.y]);
}
function turner(item) {
    const [a, b] = rotate(0, -sizeOf(item)[1] / 2 - 34 / scale, item.turn);
    return [a + item.x, b + item.y];
}
const near = ([a, b], [x, y], reach = 14) => Math.hypot(a - x, b - y) * scale < reach;
function hits(item, [x, y]) {
    const [w, h] = sizeOf(item),
        [a, b] = rotate(x - item.x, y - item.y, -item.turn),
        side = SIDES[item.side];
    if (side && (x < side[0] || x > side[0] + side[1])) return false;
    return Math.abs(a) < w / 2 + 6 && Math.abs(b) < h / 2 + 6;
}
function resize(item, k) {
    const [w, h] = sizeOf(item);
    k = Math.min(Math.max(k, 16 / Math.max(w, h)), 6000 / Math.max(w, h));
    if (item.text != null) item.size *= k;
    else {
        item.w *= k;
        item.h *= k;
    }
}
/** Holds on to straight angles. */
function straight(angle) {
    const quarter = Math.PI / 2,
        next = Math.round(angle / quarter) * quarter;
    return Math.abs(angle - next) < 0.06 ? next : angle;
}
/** Fills one side with the picture. The spine is read from top to bottom. */
function cover(item, side) {
    const [x, w] = SIDES[side],
        upright = side !== 'spine' || item.w <= item.h;
    const [a, b] = upright ? [item.w, item.h] : [item.h, item.w],
        k = Math.max(w / a, HEIGHT / b);
    Object.assign(item, { side, turn: upright ? 0 : Math.PI / 2, x: x + w / 2, y: HEIGHT / 2, w: item.w * k, h: item.h * k });
}

function addText() {
    remember();
    design.items.push({ text: tr('write'), font: 'marker', size: 54, color: '#ffffff', x: FRONT / 2, y: HEIGHT / 2, turn: 0 });
    choose(design.items.length - 1);
    repaint();
    $('ptext').focus();
    $('ptext').select();
}

async function addImage(file) {
    if (!file) return;
    const url = URL.createObjectURL(file),
        mine = tape;
    try {
        const image = new Image();
        image.src = url;
        await image.decode();
        const k = Math.min(1, LONGEST / Math.max(image.width, image.height)),
            c = canvas(Math.max(1, Math.round(image.width * k)), Math.max(1, Math.round(image.height * k)));
        const g = c.getContext('2d', { willReadFrequently: true });
        g.drawImage(image, 0, 0, c.width, c.height);
        // Only pictures with transparent parts need the larger format.
        const data = g.getImageData(0, 0, c.width, c.height).data;
        let isOpaque = true;
        for (let i = 3; i < data.length && isOpaque; i += 4) isOpaque = data[i] > 250;
        if (!studio.isOpen || tape !== mine) return;
        const src = isOpaque ? c.toDataURL('image/jpeg', 0.88) : c.toDataURL('image/png');
        remember();
        const name = `i${Object.keys(design.images).length + 1}-${Date.now().toString(36)}`;
        design.images[name] = src;
        pictures.images[name] = c;
        const item = { image: name, w: c.width, h: c.height, x: 0, y: 0, turn: 0 };
        if (isOpaque) cover(item, 'front');
        else {
            const s = Math.min((FRONT * 0.8) / c.width, (HEIGHT * 0.6) / c.height);
            Object.assign(item, { w: c.width * s, h: c.height * s, x: FRONT / 2, y: HEIGHT / 2 });
        }
        design.items.push(item);
        choose(design.items.length - 1);
        repaint();
    } catch {
        help(tr('badImage'));
    } finally {
        URL.revokeObjectURL(url);
    }
}

function choose(index) {
    selected = index;
    if (index >= 0) tool = 'move';
    show();
}

/* ---------- Mouse and pen ---------- */
const at = e => [(e.clientX - offset[0]) / scale, (e.clientY - offset[1]) / scale];
const round = x => Math.round(x * 10) / 10;
const pressure = e => (e.pointerType === 'pen' && e.pressure ? 0.35 + e.pressure * 1.3 : 1);

$('marks').addEventListener('pointerdown', e => {
    if (e.button || drag) return;
    document.activeElement?.blur();
    const p = at(e),
        item = design.items[selected];
    $('marks').setPointerCapture(e.pointerId);
    if (tool !== 'move') {
        remember();
        design.ink.push({
            color,
            width: tool === 'eraser' ? width * 2 : width,
            ...(tool === 'eraser' && { erase: true }),
            points: [round(p[0]), round(p[1]), round(pressure(e))],
        });
        drag = { kind: 'ink', id: e.pointerId };
        return repaint();
    }
    const before = snapshot();
    if (item && near(turner(item), p)) {
        drag = { kind: 'turn', id: e.pointerId, before, item, start: Math.atan2(p[1] - item.y, p[0] - item.x) - item.turn };
        return;
    }
    if (item && corners(item).some(c => near(c, p))) {
        drag = { kind: 'size', id: e.pointerId, before, item, last: Math.hypot(p[0] - item.x, p[1] - item.y) };
        return;
    }
    let hit = item && hits(item, p) ? selected : -1;
    if (hit < 0) hit = design.items.findLastIndex(i => hits(i, p));
    choose(hit);
    if (hit >= 0)
        drag = {
            kind: 'move',
            id: e.pointerId,
            before,
            item: design.items[hit],
            from: [design.items[hit].x - p[0], design.items[hit].y - p[1]],
        };
    repaint();
});
$('marks').addEventListener('pointermove', e => {
    if (!drag || e.pointerId !== drag.id) {
        const p = at(e),
            item = design?.items[selected];
        $('marks').style.cursor =
            tool !== 'move'
                ? 'crosshair'
                : item && near(turner(item), p)
                  ? 'grab'
                  : item && corners(item).some(c => near(c, p))
                    ? 'nwse-resize'
                    : design?.items.some(i => hits(i, p))
                      ? 'move'
                      : 'default';
        return;
    }
    const events = e.getCoalescedEvents?.() || [],
        item = drag.item;
    if (drag.kind === 'ink') {
        const points = design.ink.at(-1).points;
        for (const one of events.length ? events : [e]) {
            const p = at(one);
            if (Math.hypot(p[0] - points.at(-3), p[1] - points.at(-2)) > 1.5)
                points.push(round(p[0]), round(p[1]), round(pressure(one)));
        }
        return repaint();
    }
    if (!drag.saved) {
        past.push(drag.before);
        future = [];
        drag.saved = true;
    }
    const p = at(e);
    if (drag.kind === 'move') {
        item.x = p[0] + drag.from[0];
        item.y = p[1] + drag.from[1];
    }
    if (drag.kind === 'turn') item.turn = straight(Math.atan2(p[1] - item.y, p[0] - item.x) - drag.start);
    if (drag.kind === 'size') {
        const now = Math.hypot(p[0] - item.x, p[1] - item.y);
        if (now > 4) {
            resize(item, now / drag.last);
            drag.last = now;
        }
    }
    repaint();
});
for (const name of ['pointerup', 'pointercancel'])
    $('marks').addEventListener(name, e => {
        if (drag?.id === e.pointerId) {
            drag = null;
            show();
        }
    });

/* ---------- Buttons ---------- */
function help(text) {
    $('phelp').textContent = text;
}

function show() {
    const item = design.items[selected],
        isText = item?.text != null,
        style = look(tape, design);
    for (const b of document.querySelectorAll('[data-tool]')) b.setAttribute('aria-pressed', b.dataset.tool === tool);
    $('sundo').disabled = !past.length;
    $('sredo').disabled = !future.length;
    $('sreset').disabled = !result();
    $('pitem').hidden = !item;
    for (const part of document.querySelectorAll('[data-for]')) part.hidden = part.dataset.for !== (isText ? 'text' : 'image');
    $('pstyle').hidden = !!item || tool !== 'move';
    $('pwidth').hidden = tool === 'move';
    $('pw').value = width;
    $('pcolor').hidden = tool === 'eraser' || (!!item && !isText);
    for (const b of document.querySelectorAll('[data-style]')) b.setAttribute('aria-pressed', b.dataset.style === style.style);
    $('ptitle').setAttribute('aria-checked', style.title);
    if (item && !isText)
        for (const b of document.querySelectorAll('[data-side]')) b.setAttribute('aria-pressed', b.dataset.side === item.side);
    if (isText) {
        if (document.activeElement !== $('ptext')) $('ptext').value = item.text;
        for (const b of $('pfont').children) b.setAttribute('aria-pressed', b.dataset.font === item.font);
    }
    const now = isText ? item.color : tool === 'pen' ? color : style.color,
        swatches = isText || tool === 'pen' ? PENS : COLORS;
    $('pcolors').replaceChildren(
        ...swatches.map(c => {
            const b = document.createElement('button');
            b.style.background = c;
            b.setAttribute('aria-label', `${tr('color')} ${c}`);
            b.setAttribute('aria-pressed', c === now);
            b.onclick = () => paintWith(c);
            return b;
        }),
    );
    const own = document.createElement('label'),
        input = Object.assign(document.createElement('input'), { type: 'color', value: now });
    own.title = tr('ownColor');
    input.setAttribute('aria-label', own.title);
    let started = false;
    input.oninput = () => {
        paintWith(input.value, started);
        started = true;
    };
    input.onchange = () => show();
    own.append(input);
    $('pcolors').append(own);
    help(tr(tool === 'pen' ? 'helpPen' : tool === 'eraser' ? 'helpEraser' : 'helpMove'));
}

/** @param isSame Whether this still belongs to the step before, as while dragging in the color picker. */
function paintWith(c, isSame = false) {
    const item = design.items[selected];
    if (tool === 'pen') {
        color = c;
        if (!isSame) show();
        return;
    }
    if (!isSame) remember();
    if (item?.text != null) item.color = c;
    else design.color = c;
    if (!isSame) show();
    repaint();
}

const ACTIONS = {
    bigger: item => resize(item, 1.12),
    smaller: item => resize(item, 1 / 1.12),
    turn: item => (item.turn = straight(item.turn + Math.PI / 2)),
    mirror: item => (item.flip = !item.flip),
    toFront: item => {
        design.items.push(design.items.splice(design.items.indexOf(item), 1)[0]);
        selected = design.items.length - 1;
    },
    toBack: item => {
        design.items.unshift(design.items.splice(design.items.indexOf(item), 1)[0]);
        selected = 0;
    },
    delete: item => {
        design.items.splice(design.items.indexOf(item), 1);
        selected = -1;
    },
};
function act(name) {
    const item = design.items[selected];
    if (!item) return;
    remember();
    ACTIONS[name](item);
    repaint();
    show();
}

for (const b of document.querySelectorAll('[data-tool]'))
    b.onclick = () => {
        tool = b.dataset.tool;
        selected = -1;
        show();
        repaint();
    };
for (const b of document.querySelectorAll('[data-act]')) b.onclick = () => act(b.dataset.act);
for (const b of document.querySelectorAll('[data-side]'))
    b.onclick = () => {
        const item = design.items[selected];
        if (!item) return;
        remember();
        cover(item, b.dataset.side);
        repaint();
        show();
    };
for (const b of document.querySelectorAll('[data-style]'))
    b.onclick = () => {
        remember();
        design.style = b.dataset.style;
        repaint();
        show();
    };
$('ptitle').onclick = () => {
    remember();
    design.title = !look(tape, design).title;
    repaint();
    show();
};
$('pw').oninput = () => (width = +$('pw').value);
$('stext').onclick = addText;
$('simage').onclick = () => $('sfile').click();
$('sfile').onchange = () => {
    addImage($('sfile').files[0]);
    $('sfile').value = '';
};
$('sundo').onclick = () => step(past, future);
$('sredo').onclick = () => step(future, past);
$('sreset').onclick = () => {
    remember();
    design = { v: 1, items: [], ink: [], images: design.images };
    selected = -1;
    repaint();
    show();
};
$('scancel').onclick = () => close(undefined);
$('sdone').onclick = () => close(result());
let isWriting = false;
$('ptext').onfocus = () => (isWriting = false);
$('ptext').oninput = () => {
    const item = design.items[selected];
    if (item?.text == null) return;
    if (!isWriting) {
        remember();
        isWriting = true;
    }
    item.text = $('ptext').value;
    repaint();
};
$('pfont').append(
    ...Object.keys(FONTS).map(name => {
        const b = document.createElement('button');
        b.dataset.font = name;
        b.style.fontFamily = FONTS[name];
        b.textContent = 'Aa 1990';
        b.onclick = () => {
            remember();
            design.items[selected].font = name;
            repaint();
            show();
        };
        return b;
    }),
);

addEventListener('keydown', e => {
    if (!studio.isOpen) return;
    const isTyping = e.target.id === 'ptext',
        key = e.key.toLowerCase();
    if (key === 'escape') {
        e.preventDefault();
        // Changes are only thrown away with the button.
        return isTyping ? e.target.blur() : selected >= 0 ? (choose(-1), repaint()) : past.length || close(undefined);
    }
    if (isTyping) return;
    if ((e.metaKey || e.ctrlKey) && key === 'z') {
        e.preventDefault();
        return e.shiftKey ? step(future, past) : step(past, future);
    }
    if (e.metaKey || e.ctrlKey || e.altKey || selected < 0) return;
    const move = { arrowleft: [-1, 0], arrowright: [1, 0], arrowup: [0, -1], arrowdown: [0, 1] }[key];
    if (key === 'backspace' || key === 'delete') {
        e.preventDefault();
        act('delete');
    } else if (move && e.target.type !== 'range') {
        e.preventDefault();
        if (!e.repeat) remember();
        const item = design.items[selected],
            far = e.shiftKey ? 10 : 2;
        item.x += move[0] * far;
        item.y += move[1] * far;
        repaint();
    }
});
for (const name of ['dragover', 'drop'])
    addEventListener(name, e => {
        e.preventDefault();
        $('studio').classList.toggle('over', studio.isOpen && name === 'dragover');
        if (name === 'drop' && studio.isOpen) addImage(e.dataTransfer.files[0]);
    });
addEventListener('dragleave', () => $('studio').classList.remove('over'));
addEventListener('resize', () => studio.isOpen && repaint());
