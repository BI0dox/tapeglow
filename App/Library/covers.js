// Draws the cardboard sleeve of a tape as one flat picture: front, spine and back side by side.
import { tr } from './strings.js';

export const FRONT = 424,
    SPINE = 113,
    BACK = FRONT + SPINE,
    WIDTH = BACK + FRONT,
    HEIGHT = 768;
export const COLORS = [
    '#2f6fd0',
    '#c23b2e',
    '#2ca6a4',
    '#e0567f',
    '#4c8f3f',
    '#e8743b',
    '#5e5ce6',
    '#8c2f24',
    '#0e5561',
    '#7a2d6e',
    '#1a1f3d',
    '#167f7a',
];
const NIGHT = ['#1a0b3b', '#0f3d5c', '#4a1450', '#1a1f3d'];
export const FONTS = {
    marker: '"Permanent Marker",cursive',
    poster: '"Bowlby One",sans-serif',
    typewriter: '"Special Elite",serif',
    neon: 'Monoton,sans-serif',
    plain: 'system-ui,sans-serif',
};
export const SIDES = { front: [0, FRONT], spine: [FRONT, SPINE], rear: [BACK, FRONT], whole: [0, WIDTH] };

export const canvas = (w, h) => Object.assign(document.createElement('canvas'), { width: w, height: h });
export const rect = (g, x, y, w, h, color) => {
    g.fillStyle = color;
    g.fillRect(x, y, w, h);
};
export const circle = (g, x, y, r, color) => {
    g.fillStyle = color;
    g.beginPath();
    g.arc(x, y, Math.max(0, r), 0, 7);
    g.fill();
};
export const polygon = (g, color, ...points) => {
    g.fillStyle = color;
    g.beginPath();
    points.forEach(([x, y], i) => (i ? g.lineTo(x, y) : g.moveTo(x, y)));
    g.closePath();
    g.fill();
};
/** The same number for the same n, always between 0 and 1. */
export const random = n => {
    const s = Math.sin(n * 127.1 + 11.7) * 43758.5453;
    return s - Math.floor(s);
};

export function hash(text) {
    let h = 2166136261;
    for (const c of text) h = Math.imul(h ^ c.codePointAt(0), 16777619);
    return h >>> 0;
}

function fit(g, text, font, size, width) {
    do g.font = `${size}px ${font}`;
    while (g.measureText(text).width > width && size-- > 8);
    return size;
}

function lines(g, text, font, size, width) {
    const result = [];
    let line = '';
    g.font = `${size}px ${font}`;
    for (const word of text.split(/\s+/)) {
        const longer = line ? line + ' ' + word : word;
        if (line && g.measureText(longer).width > width) {
            result.push(line);
            line = word;
        } else line = longer;
    }
    result.push(line);
    return result;
}

function clipped(g, x, y, w, h, draw) {
    g.save();
    g.beginPath();
    g.rect(x, y, w, h);
    g.clip();
    g.translate(x, y);
    draw();
    g.restore();
}

function fill(g, image, w, h) {
    const k = Math.max(w / image.width, h / image.height);
    g.drawImage(image, (w - image.width * k) / 2, (h - image.height * k) / 2, image.width * k, image.height * k);
}

/** What the sleeve looks like as long as nobody has changed it. */
export function look(tape, design) {
    const h = hash(tape.id),
        chance = n => random((h % 9973) + n),
        font = chance(1) < 0.45 ? 'poster' : chance(1) < 0.85 ? 'typewriter' : 'neon';
    const choice = font === 'neon' ? NIGHT : COLORS;
    return {
        color: design?.color || choice[Math.floor(chance(2) * choice.length)],
        style: design?.style || (chance(0) < 0.36 ? 'label' : 'picture'),
        title: design?.title ?? true,
        font: FONTS[font],
        isNeon: font === 'neon',
    };
}

const length = tape =>
    !tape.seconds
        ? ''
        : tape.seconds < 60
          ? tr('seconds', Math.round(tape.seconds))
          : tr('minutes', Math.round(tape.seconds / 60));

function spineTitle(g, text, font, color, left, right) {
    g.save();
    g.translate(FRONT + SPINE / 2, 0);
    g.rotate(Math.PI / 2);
    g.textAlign = 'left';
    g.textBaseline = 'middle';
    g.fillStyle = color;
    fit(g, text, font, 58, HEIGHT - left - right);
    g.fillText(text, left, 2);
    g.restore();
}

function picture(g, tape, pictures, { color, font, isNeon, title }) {
    const still = pictures.front;
    clipped(g, 0, 0, FRONT, HEIGHT, () => {
        if (still) fill(g, still, FRONT, HEIGHT);
        const shade = g.createLinearGradient(0, 0, 0, HEIGHT);
        if (title)
            for (const [at, alpha] of [
                [0, ''],
                [0.16, 'cc'],
                [0.36, '00'],
                [0.84, '00'],
                [1, ''],
            ])
                shade.addColorStop(at, color + alpha);
        else shade.addColorStop(0, color + '00');
        g.fillStyle = shade;
        g.fillRect(0, 0, FRONT, HEIGHT);
        if (!title) return;
        g.textAlign = 'center';
        g.textBaseline = 'alphabetic';
        let y = 26;
        const words = lines(g, tape.title, font, 58, FRONT - 50),
            most = 4;
        if (words.length > most) words.splice(most - 1, words.length, words.slice(most - 1).join(' '));
        for (const line of words) {
            const size = fit(g, line, font, 82, FRONT - 52);
            y += size * 0.98;
            g.fillStyle = '#0007';
            g.fillText(line, FRONT / 2 + 3, y + 3);
            g.fillStyle = isNeon ? '#ffe45c' : '#fff';
            g.fillText(line, FRONT / 2, y);
        }
        g.fillStyle = '#fff';
        if (tape.date) {
            fit(g, tape.date, FONTS.typewriter, 25, FRONT - 60);
            g.fillText(tape.date, FRONT / 2, HEIGHT - 52);
        }
        g.font = '600 15px system-ui';
        g.fillText(length(tape), FRONT / 2, HEIGHT - 22);
    });
    if (still) clipped(g, FRONT, 0, SPINE, 112, () => fill(g, still, SPINE, 112));
    rect(g, FRONT, 112, SPINE, 5, '#fff');
    if (title) spineTitle(g, tape.title, font, isNeon ? '#ffe45c' : '#fff', 136, tape.year ? 100 : 24);
    if (title && tape.year) {
        g.save();
        g.translate(FRONT + SPINE / 2, HEIGHT - 20);
        g.rotate(Math.PI / 2);
        g.textAlign = 'right';
        g.textBaseline = 'middle';
        g.font = '600 24px system-ui';
        g.fillStyle = '#fffc';
        g.fillText(tape.year, 0, 0);
        g.restore();
    }
    clipped(g, BACK, 0, FRONT, HEIGHT, () => {
        (pictures.back || []).forEach(
            (image, i) => image && clipped(g, 34, 50 + i * 150, 150, 112, () => fill(g, image, 150, 112)),
        );
        g.textAlign = 'left';
        g.textBaseline = 'alphabetic';
        const about = [tape.notes, tape.people].filter(Boolean).join('\n').replace(/([.!?…])?\s*\n/g, (_, end) => (end || '.') + ' ') || tr('recorded');
        const text = lines(g, about, FONTS.typewriter, 21, 180);
        g.fillStyle = '#fff';
        text.slice(0, 18).forEach((line, i) => g.fillText(i === 17 && text.length > 18 ? '…' : line, 208, 72 + i * 29, 190));
        g.fillRect(270, 640, 120, 74);
        for (let i = 0; i < 22; i++) rect(g, 278 + i * 4.8, 648, 1 + 3 * random(i + (hash(tape.id) % 99)), 58, '#111');
    });
}

function label(g, tape, { color, title }) {
    const paper = '#f3efe6';
    rect(g, 0, 0, WIDTH, HEIGHT, paper);
    const stripes = x =>
        clipped(g, x, 0, FRONT, HEIGHT, () => {
            const w = FRONT;
            [color, '#ff9f0a', '#ff385c', '#5e5ce6'].forEach((c, i) =>
                polygon(
                    g,
                    c,
                    [0, HEIGHT * 0.98 - i * 44],
                    [w, HEIGHT * 0.62 - i * 44],
                    [w, HEIGHT * 0.62 - i * 44 - 44],
                    [0, HEIGHT * 0.98 - i * 44 - 44],
                ),
            );
            polygon(g, color, [0, HEIGHT * 0.98], [w, HEIGHT * 0.62], [w, HEIGHT], [0, HEIGHT]);
        });
    stripes(0);
    stripes(BACK);
    const hours = Math.min(4, Math.max(2, Math.ceil((tape.seconds || 0) / 3600)));
    g.textAlign = 'left';
    g.textBaseline = 'alphabetic';
    g.fillStyle = color;
    g.font = `110px ${FONTS.poster}`;
    g.fillText('E' + hours * 60, 24, 122);
    g.fillStyle = '#333';
    g.font = '600 21px system-ui';
    g.fillText(tr('tapeHours', hours), 29, 158, FRONT - 50);
    if (title) {
        g.save();
        g.translate(FRONT / 2, 300);
        g.rotate(-0.03);
        rect(g, -179, -94, 366, 196, '#0002');
        rect(g, -184, -100, 368, 196, '#fff');
        for (let i = 0; i < 3; i++) rect(g, -164, -38 + i * 58, 328, 2, '#b8c4d6');
        g.fillStyle = '#1d2b6b';
        g.textAlign = 'center';
        let text = lines(g, tape.title, FONTS.marker, 50, 320);
        if (text.length > 2) text = [text[0], text.slice(1).join(' ')];
        text.forEach((line, i) => {
            fit(g, line, FONTS.marker, 54, 322);
            g.fillText(line, 0, (text.length > 1 ? -46 : -30) + i * 56);
        });
        if (tape.date) {
            fit(g, tape.date, FONTS.marker, 44, 322);
            g.fillText(tape.date, 0, 82);
        }
        g.restore();
    }
    for (const [y, h, c] of [
        [0, 84, color],
        [84, 10, '#ff9f0a'],
        [94, 10, '#ff385c'],
        [104, 10, '#5e5ce6'],
        [HEIGHT - 34, 34, color],
    ])
        rect(g, FRONT, y, SPINE, h, c);
    rect(g, FRONT + 16, 134, SPINE - 32, HEIGHT - 190, '#fff');
    if (title)
        spineTitle(
            g,
            tape.year && !tape.title.includes(tape.year) ? `${tape.title} ${tape.year}` : tape.title,
            FONTS.marker,
            '#1d2b6b',
            152,
            78,
        );
}

/** Draws one picture or text that was put on the cover by hand. */
export function drawItem(g, item, images) {
    const [x, w] = SIDES[item.side] || SIDES.whole;
    g.save();
    if (item.side) {
        g.beginPath();
        g.rect(x, 0, w, HEIGHT);
        g.clip();
    }
    g.translate(item.x, item.y);
    g.rotate(item.turn || 0);
    if (item.flip) g.scale(-1, 1);
    if (item.text != null) {
        g.font = `${item.size}px ${FONTS[item.font] || FONTS.marker}`;
        g.textAlign = 'center';
        g.textBaseline = 'middle';
        g.fillStyle = item.color;
        const rows = item.text.split('\n');
        rows.forEach((row, i) => g.fillText(row, 0, (i - (rows.length - 1) / 2) * item.size * 1.1));
    } else if (images[item.image]) g.drawImage(images[item.image], -item.w / 2, -item.h / 2, item.w, item.h);
    g.restore();
}

/** Draws what was scribbled with the pen. The eraser removes only the ink, so ink needs a layer of its own. */
export function drawInk(g, ink) {
    if (!ink?.length) return;
    const layer = canvas(WIDTH, HEIGHT),
        p = layer.getContext('2d');
    p.lineCap = p.lineJoin = 'round';
    for (const line of ink) {
        p.globalCompositeOperation = line.erase ? 'destination-out' : 'source-over';
        p.strokeStyle = p.fillStyle = line.color;
        const q = line.points;
        for (let i = 0; i < q.length; i += 3) {
            const width = line.width * q[i + 2];
            if (i === 0) {
                p.beginPath();
                p.arc(q[0], q[1], width / 2, 0, 7);
                p.fill();
                continue;
            }
            p.lineWidth = width;
            p.beginPath();
            p.moveTo(q[i - 3], q[i - 2]);
            p.lineTo(q[i], q[i + 1]);
            p.stroke();
        }
    }
    g.drawImage(layer, 0, 0);
}

/**
 * @param target Canvas of at least WIDTH × HEIGHT.
 * @param tape What the app knows about the recording.
 * @param pictures Stills of the recording, and the images of the design by name.
 * @param design What was changed by hand, or nothing.
 */
export function drawCover(target, tape, pictures = {}, design = null) {
    const g = target.getContext('2d'),
        style = look(tape, design);
    g.setTransform(1, 0, 0, 1, 0, 0);
    rect(g, 0, 0, target.width, HEIGHT, style.color);
    if (style.style === 'picture') picture(g, tape, pictures, style);
    else if (style.style === 'label') label(g, tape, style);
    else if (style.title) spineTitle(g, tape.title, FONTS.poster, '#fff', 40, 40);
    for (const item of design?.items || []) drawItem(g, item, pictures.images || {});
    drawInk(g, design?.ink);
    // Signs of use along the edges
    const n = hash(tape.id) % 97;
    for (let i = 0; i < 70; i++) {
        const edge = [0, FRONT, BACK, WIDTH][i % 4];
        rect(
            g,
            edge - 1.5 * random(i + 2),
            random(i + n * 7) * HEIGHT,
            3 * random(i + 5),
            6 + 26 * random(i + 9),
            `rgba(255,255,255,${0.12 + 0.3 * random(i)})`,
        );
    }
    return target;
}

const load = src =>
    new Promise(resolve => {
        const image = new Image();
        image.onload = () => resolve(image);
        image.onerror = () => resolve(null);
        image.src = src;
    });

/** Loads the images of a design. */
export const loadImages = async design =>
    Object.fromEntries(
        await Promise.all(Object.entries(design?.images || {}).map(async ([name, src]) => [name, await load(src)])),
    );

/** Loads the pictures that a cover needs. */
export async function loadPictures(tape, design, address) {
    if (look(tape, design).style !== 'picture') return { images: await loadImages(design) };
    const version = `&v=${tape.version}`;
    const [front, images, ...back] = await Promise.all([
        load(tape.hasPhoto ? address('photo', tape.id, '?' + version) : address('still', tape.id, '?at=0.3' + version)),
        loadImages(design),
        ...[0.18, 0.5, 0.8].map(at => load(address('still', tape.id, `?at=${at}${version}`))),
    ]);
    return { front, back, images };
}
