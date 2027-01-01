import * as T from 'three';
import * as C from 'cannon-es';
import { RoomEnvironment } from './vendor/RoomEnvironment.js';
import { RoundedBoxGeometry } from './vendor/RoundedBoxGeometry.js';
import { use, tr } from './strings.js';
import { send, on, address } from './bridge.js';
import {
    canvas,
    rect,
    circle as circ,
    polygon as poly,
    random as rnd,
    drawCover,
    loadPictures,
    look as lookOf,
    WIDTH,
    HEIGHT as AH,
    FRONT as FW,
    SPINE as SW,
} from './covers.js';
import { studio } from './studio.js';

const $ = id => document.getElementById(id),
    { PI, sin, cos, min, max, abs, floor } = Math;
const clamp = (x, a, b) => min(b, max(a, x)),
    lerp = (a, b, k) => a + (b - a) * k;
const ease = k => k * k * (3 - 2 * k);

// What the app knows: language, settings, recordings and where they stand. Without the app nothing is shown.
const setup = await new Promise(resolve => {
    on('setup', resolve);
    send('ready');
});
use(setup.language);
const settings = setup.settings;
const saveSettings = () => send('settings', { settings });
document.documentElement.style.setProperty('--top', `${setup.top ?? 14}px`);

/* ---------- The room ---------- */
await Promise.race([
    Promise.all(
        ['Bowlby One', 'Monoton', 'Permanent Marker', 'Special Elite', 'VT323'].map(f => document.fonts.load(`40px "${f}"`)),
    ),
    new Promise(r => setTimeout(r, 3500)),
]).catch(() => {});
const el = $('c'),
    ren = new T.WebGLRenderer({ canvas: el, antialias: true });
ren.shadowMap.enabled = true;
ren.shadowMap.type = T.PCFShadowMap;
ren.toneMapping = T.NeutralToneMapping;
ren.toneMappingExposure = 1.05;
const scene = new T.Scene();
scene.background = new T.Color('#174a50');
const pm = new T.PMREMGenerator(ren);
scene.environment = pm.fromScene(new RoomEnvironment(), 0.04).texture;
scene.environmentIntensity = 0.42;
const cam = new T.PerspectiveCamera(30, 1, 0.8, 70);
const aniso = ren.capabilities.getMaxAnisotropy();
const tex = (c, o = {}) => {
    const t = new T.CanvasTexture(c);
    t.colorSpace = T.SRGBColorSpace;
    t.anisotropy = aniso;
    return Object.assign(t, o);
};
const mat = (color, roughness = 0.6, o = {}) => new T.MeshStandardMaterial({ color, roughness, ...o });
const add = (p, geo, m, x = 0, y = 0, z = 0, cast = true) => {
    const o = new T.Mesh(geo, m);
    o.position.set(x, y, z);
    o.castShadow = cast;
    o.receiveShadow = true;
    p.add(o);
    return o;
};
const box = (w, h, d) => new T.BoxGeometry(w, h, d),
    rbox = (w, h, d, r = 0.06, s = 3) => new RoundedBoxGeometry(w, h, d, s, r);
const cyl = (r, h, n = 32, r2 = r) => new T.CylinderGeometry(r2, r, h, n);

const key = new T.SpotLight('#ffe2bd', 620, 40, 0.62, 0.6, 1.75);
key.position.set(-5, 13, 12);
key.target.position.set(0.5, 1.6, 0);
key.castShadow = true;
key.shadow.mapSize.set(4096, 4096);
key.shadow.camera.near = 5;
key.shadow.bias = -0.00012;
key.shadow.normalBias = 0.012;
key.shadow.radius = 2.6;
// Shadows are drawn anew only when something has moved, see `drawRoom`.
ren.shadowMap.autoUpdate = false;
scene.matrixWorldAutoUpdate = false;
scene.add(key, key.target);
const fill = new T.DirectionalLight('#9fd6ff', 0.45);
fill.position.set(8, 5, 9);
scene.add(fill);
const glow = new T.PointLight('#6bb8ff', 0, 9, 1.6);
scene.add(glow);

function woodTex(a, b, seed, rx, ry) {
    const c = canvas(512, 256),
        g = c.getContext('2d');
    rect(g, 0, 0, 512, 256, a);
    for (let i = 0; i < 150; i++) {
        g.strokeStyle = b;
        g.globalAlpha = 0.05 + 0.16 * rnd(i + seed);
        g.lineWidth = 0.6 + 2.2 * rnd(i + seed * 3);
        g.beginPath();
        const y = rnd(i * 2 + seed) * 256,
            f = 0.006 + 0.01 * rnd(i + 4);
        for (let x = 0; x <= 512; x += 16) g.lineTo(x, y + sin(x * f + i) * 5 * rnd(i + seed + 1));
        g.stroke();
    }
    g.globalAlpha = 1;
    return tex(c, { wrapS: T.RepeatWrapping, wrapT: T.RepeatWrapping, repeat: new T.Vector2(rx, ry) });
}
const wood = new T.MeshStandardMaterial({ map: woodTex('#a5642f', '#4e2509', 3, 1.4, 0.5), roughness: 0.5 });
const woodV = new T.MeshStandardMaterial({ map: woodTex('#a5642f', '#4e2509', 7, 0.55, 1.3), roughness: 0.5 });
woodV.map.rotation = PI / 2;
const woodIn = new T.MeshStandardMaterial({ map: woodTex('#7a4520', '#36180a', 5, 1.4, 1), roughness: 0.75 });
const deskM = new T.MeshStandardMaterial({ map: woodTex('#a36a3c', '#5c2d10', 9, 3, 2.2), roughness: 0.42 });
var wallM;
{
    // The wall with the three stripes of Tapeglow
    const c = canvas(2048, 1536),
        g = c.getContext('2d');
    rect(g, 0, 0, 2048, 1536, '#1f6a70');
    for (let i = 0; i < 9000; i++) {
        g.fillStyle = i % 2 ? '#ffffff07' : '#00000009';
        g.fillRect(rnd(i) * 2048, rnd(i + 0.5) * 1536, 3, 3);
    }
    g.lineWidth = 46;
    ['#ff9f0a', '#ff385c', '#5e5ce6'].forEach((k, i) => {
        g.strokeStyle = k;
        g.beginPath();
        const o = i * 46,
            y = 560 + o;
        g.moveTo(0, y);
        g.lineTo(980, y);
        g.arc(980, y + 330 - o, 330 - o, -PI / 2, 0);
        g.lineTo(1310 - o, 1536);
        g.stroke();
    });
    wallM = mat('#fff', 0.95, { map: tex(c) });
}
add(scene, box(40, 0.5, 8.6), deskM, 0, -0.25, 2.9);
add(scene, box(40, 6, 0.2), mat('#5a3015', 0.7), 0, -3.4, 7);

/* ---------- Physics ---------- */
const world = new C.World({ gravity: new C.Vec3(0, -78, 0) });
world.allowSleep = true;
world.solver.iterations = 22;
world.broadphase = new C.SAPBroadphase(world);
world.defaultContactMaterial.friction = 0.42;
world.defaultContactMaterial.restitution = 0.2;
world.defaultContactMaterial.contactEquationStiffness = 4e6;
world.defaultContactMaterial.contactEquationRelaxation = 4;
const solid = (w, h, d, x, y, z) => {
    const b = new C.Body({
        type: C.Body.STATIC,
        shape: new C.Box(new C.Vec3(w / 2, h / 2, d / 2)),
        position: new C.Vec3(x, y, z),
    });
    world.addBody(b);
    return b;
};
const wall = (x, y, z, ax, ay) => {
    const b = new C.Body({ type: C.Body.STATIC, shape: new C.Plane(), position: new C.Vec3(x, y, z) });
    b.quaternion.setFromEuler(ax, ay, 0);
    world.addBody(b);
    return b;
};
wall(0, 0, 0, -PI / 2, 0);
wall(0, 0, -1.4, 0, 0);
const wf = wall(0, 0, 4.6, 0, PI),
    wl = wall(-6, 0, 0, 0, PI / 2),
    wr = wall(6, 0, 0, 0, -PI / 2),
    wt = wall(0, 14, 0, PI / 2, 0);
// The room ends exactly where the window ends, so no tape can disappear.
const frus = new T.Frustum();
function borders() {
    cam.position.copy(base.p);
    cam.lookAt(base.t);
    cam.updateProjectionMatrix();
    cam.updateMatrixWorld();
    frus.setFromProjectionMatrix(new T.Matrix4().multiplyMatrices(cam.projectionMatrix, cam.matrixWorldInverse));
    for (const [b, i] of [
        [wr, 0],
        [wl, 1],
        [wt, 3],
    ]) {
        const n = frus.planes[i].normal;
        b.position.copy(n.clone().multiplyScalar(-frus.planes[i].constant));
        b.quaternion.setFromVectors(new C.Vec3(0, 0, 1), new C.Vec3(n.x, n.y, n.z));
        b.aabbNeedsUpdate = true;
    }
    const a = new T.Raycaster();
    a.setFromCamera(new T.Vector2(0, -1), cam);
    const o = a.ray.origin,
        d = a.ray.direction;
    wf.position.z = min(7, o.z - (o.y / d.y) * d.z);
    wf.aabbNeedsUpdate = true;
    wakeAll();
}

/* ---------- Shelves: two sides of a revolving door, the back always shows the next shelf ---------- */
const IW = 4.5,
    ROW = 2.12,
    BT = 0.14,
    N = 15,
    NORM = 11,
    SLOTS = 30,
    PZ = -1.42,
    shelf = new T.Group();
scene.add(shelf);
const shelfB = [];
const plaqueM = new T.MeshStandardMaterial({ color: '#d9b25a', metalness: 0.85, roughness: 0.3 });
function face(first) {
    const f = new T.Group();
    shelf.add(f);
    const board = (w, h, d, x, y, z) => {
        add(f, rbox(w, h, d, 0.025, 2), h > 1 ? woodV : wood, x, y, z);
        if (first) shelfB.push([solid(w, h, d, x, y, z), x, y, z]);
    };
    for (let i = 0; i < 3; i++) board(IW + BT * 2, BT, 1.38, 0, BT / 2 + i * (ROW + BT), -0.7);
    for (const x of [-1, 1]) board(BT, ROW * 2 + BT * 3, 1.4, x * (IW / 2 + BT / 2), ROW + BT * 1.5, -0.69);
    board(3, 0.52, 0.14, 0, ROW * 2 + BT * 3 + 0.24, -0.14);
    f.userData.rear = add(f, box(IW, ROW * 2 + BT * 2, 0.05), woodIn, 0, ROW + BT * 1.5, -1.34, false);
    f.userData.plate = add(f, rbox(2.6, 0.36, 0.05, 0.02, 2), plaqueM, 0, ROW * 2 + BT * 3 + 0.25, -0.06);
    f.userData.text = add(
        f,
        new T.PlaneGeometry(2.56, 0.32),
        new T.MeshStandardMaterial({ metalness: 0.5, roughness: 0.36 }),
        0,
        ROW * 2 + BT * 3 + 0.25,
        -0.0335,
        false,
    );
    add(f, rbox(0.4, 0.23, 0.03, 0.012, 2), plaqueM, 2.13, 0.135, 0.008);
    f.userData.num = add(
        f,
        new T.PlaneGeometry(0.38, 0.21),
        new T.MeshStandardMaterial({ metalness: 0.5, roughness: 0.36 }),
        2.13,
        0.135,
        0.0245,
        false,
    );
    const lo = new T.Group(),
        up = new T.Group(),
        lo2 = new T.Group(),
        up2 = new T.Group();
    f.add(lo, up, lo2, up2);
    f.userData.deco = [
        [lo, up],
        [lo2, up2],
    ];
    const v = new T.LatheGeometry(
        [
            [0, 0],
            [0.24, 0],
            [0.3, 0.12],
            [0.33, 0.4],
            [0.24, 0.75],
            [0.12, 0.95],
            [0.14, 1.12],
            [0.18, 1.16],
        ].map(p => new T.Vector2(...p)),
        40,
    );
    add(lo, v, mat('#e8743b', 0.28), 1.82, BT, -0.6);
    for (let i = 0; i < 5; i++) {
        const q = add(lo, cyl(0.012, 0.8, 6), mat('#c9a45e', 0.9), 1.82 + (i - 2) * 0.05, BT + 1.45, -0.6);
        q.rotation.set(((i % 3) - 1) * 0.12, 0, -(i - 2) * 0.13);
        const p = add(
            lo,
            new T.SphereGeometry(0.075, 10, 8),
            mat('#e6c98a', 1),
            1.82 + (i - 2) * 0.105,
            BT + 1.83 - abs(i - 2) * 0.03,
            -0.6 + ((i % 3) - 1) * 0.05,
        );
        p.scale.y = 1.6;
    }
    {
        const q = new T.Group();
        up.add(q);
        q.position.set(1.62, ROW + BT * 2, -0.55);
        add(q, rbox(1.1, 0.72, 0.36, 0.06), mat('#efe6d2', 0.4), 0, 0.36, 0);
        const gr = canvas(128, 128),
            g = gr.getContext('2d');
        rect(g, 0, 0, 128, 128, '#3a3a3a');
        for (let y = 0; y < 16; y++) for (let x = 0; x < 16; x++) circ(g, 4 + x * 8, 4 + y * 8, 2.4, '#0d0d0d');
        add(q, new T.CircleGeometry(0.24, 40), mat('#fff', 0.6, { map: tex(gr) }), -0.24, 0.36, 0.183, false);
        add(q, box(0.4, 0.13, 0.02), mat('#ffd98a', 0.3), 0.25, 0.5, 0.18, false);
        for (const x of [0.13, 0.37]) {
            const k = add(q, cyl(0.075, 0.06), mat('#c0432c', 0.4), x, 0.25, 0.2);
            k.rotation.x = PI / 2;
        }
        const h = add(q, new T.TorusGeometry(0.42, 0.025, 8, 30, PI), mat('#9aa0a6', 0.3, { metalness: 0.8 }), 0, 0.68, 0);
        h.scale.y = 0.55;
    }
    // The other decoration: cactus and alarm clock
    {
        const g = mat('#3f8f55', 0.7);
        add(lo2, cyl(0.3, 0.5, 32, 0.24), mat('#f0ece0', 0.4), 1.72, BT + 0.25, -0.6);
        add(lo2, new T.CapsuleGeometry(0.2, 0.75, 8, 20), g, 1.72, BT + 0.95, -0.6);
        for (const x of [-1, 1]) {
            const a = add(lo2, new T.CapsuleGeometry(0.09, 0.22, 6, 14), g, 1.72 + x * 0.33, BT + 1.02 + x * 0.12, -0.6);
            a.rotation.z = x * 0.2;
            const e = add(lo2, cyl(0.08, 0.2, 12), g, 1.72 + x * 0.24, BT + 0.88 + x * 0.12, -0.6);
            e.rotation.z = PI / 2;
        }
        add(lo2, new T.SphereGeometry(0.09, 12, 10), mat('#ff385c', 0.6), 1.72, BT + 1.55, -0.6);
    }
    {
        const q = new T.Group();
        up2.add(q);
        q.position.set(1.65, ROW + BT * 2 + 0.46, -0.5);
        const m = mat('#2ca6a4', 0.3),
            b = add(q, cyl(0.38, 0.26, 48), m);
        b.rotation.x = PI / 2;
        const c = canvas(256, 256),
            g = c.getContext('2d');
        rect(g, 0, 0, 256, 256, '#fdf8ea');
        for (let i = 0; i < 12; i++) {
            g.save();
            g.translate(128, 128);
            g.rotate((i * PI) / 6);
            rect(g, -4, -112, 8, i % 3 ? 14 : 28, '#1c1b38');
            g.restore();
        }
        g.lineCap = 'round';
        g.strokeStyle = '#1c1b38';
        g.lineWidth = 12;
        g.beginPath();
        g.moveTo(84, 102);
        g.lineTo(128, 128);
        g.lineTo(166, 62);
        g.stroke();
        circ(g, 128, 128, 10, '#ff385c');
        add(q, new T.CircleGeometry(0.32, 48), mat('#fff', 0.5, { map: tex(c) }), 0, 0, 0.132, false);
        for (const x of [-1, 1]) {
            const h = add(
                q,
                new T.SphereGeometry(0.15, 20, 12, 0, 7, 0, PI / 2),
                mat('#d9b25a', 0.3, { metalness: 0.8 }),
                x * 0.25,
                0.33,
                0,
            );
            h.rotation.z = -x * 0.6;
            const l = add(q, cyl(0.03, 0.2, 10), m, x * 0.24, -0.38, 0);
            l.rotation.z = x * 0.4;
        }
    }
    f.traverse(o => (o.userData.turn = true));
    f.userData.plate.userData.plaque = f.userData.text.userData.plaque = true;
    return f;
}
const faces = [face(true), face(false)];
const disc = add(shelf, cyl(2.79, 0.14, 96), mat('#6b3d1c', 0.55), 0, -0.058, PZ);
disc.userData.turn = true;
let wallG;
function buildWall(wy) {
    if (wallG) {
        scene.remove(wallG);
        wallG.traverse(o => o.geometry?.dispose());
    }
    wallG = new T.Group();
    scene.add(wallG);
    const x = shelf.position.x,
        y = shelf.position.y,
        hw = 2.86,
        top = y + 5.38,
        R = 0.5,
        open = (p, g) => {
            p.moveTo(x - hw - g, y);
            p.lineTo(x + hw + g, y);
            p.lineTo(x + hw + g, top - R);
            p.quadraticCurveTo(x + hw + g, top + g, x + hw - R, top + g);
            p.lineTo(x - hw + R, top + g);
            p.quadraticCurveTo(x - hw - g, top + g, x - hw - g, top - R);
            p.lineTo(x - hw - g, y);
            return p;
        };
    const s = new T.Shape(
        [
            [-18, wy - 13.5],
            [18, wy - 13.5],
            [18, wy + 13.5],
            [-18, wy + 13.5],
        ].map(p => new T.Vector2(...p)),
    );
    s.holes.push(open(new T.Path(), 0));
    const g = new T.ShapeGeometry(s, 16),
        u = g.attributes.uv;
    for (let i = 0; i < u.count; i++) u.setXY(i, (u.getX(i) + 18) / 36, (u.getY(i) - wy + 13.5) / 27);
    add(wallG, g, wallM, 0, 0, PZ, false);
    const fr = open(new T.Shape(), 0.13);
    fr.holes.push(open(new T.Path(), 0));
    add(wallG, new T.ExtrudeGeometry(fr, { depth: 0.07, bevelEnabled: false, curveSegments: 12 }), wood, 0, 0, PZ);
    const n = add(
        wallG,
        box(5.86, 5.5, 3.1),
        mat('#241320', 1, { side: T.BackSide, envMapIntensity: 0.4 }),
        x,
        y + 2.9,
        PZ - 1.62,
        false,
    );
    n.position.y = y + 2.69;
}
// Plaques
const plaqueTex = new Map();
function plaque(sh) {
    let e = plaqueTex.get(sh.id);
    if (!e) {
        const c = canvas(1024, 128);
        e = { c, t: tex(c) };
        plaqueTex.set(sh.id, e);
    }
    if (e.n !== sh.name) {
        e.n = sh.name;
        const g = e.c.getContext('2d'),
            l = g.createLinearGradient(0, 0, 1024, 128);
        ['#e9c873', '#fbe7ab', '#d9b25a', '#f3d88e', '#cfa548'].forEach((k, i) => l.addColorStop(i / 4, k));
        g.fillStyle = l;
        g.fillRect(0, 0, 1024, 128);
        for (let i = 0; i < 160; i++) {
            g.fillStyle = i % 2 ? '#fff1' : '#5a3a0012';
            g.fillRect(0, rnd(i) * 128, 1024, 1);
        }
        g.strokeStyle = '#7a5518';
        g.lineWidth = 3;
        g.strokeRect(12, 12, 1000, 104);
        for (const x of [40, 984]) {
            circ(g, x, 64, 11, '#8a6424');
            rect(g, x - 9, 62, 18, 4, '#4a3208');
        }
        g.textAlign = 'center';
        g.textBaseline = 'middle';
        const q = sh.name || tr('plaqueEmpty');
        let z = 70;
        do g.font = `600 ${z}px Georgia,serif`;
        while (g.measureText(q).width > 860 && z-- > 16);
        g.fillStyle = '#fff6';
        g.fillText(q, 512, 70);
        g.fillStyle = sh.name ? '#3d2704' : '#3d270488';
        g.fillText(q, 512, 68);
        e.t.needsUpdate = true;
    }
    return e.t;
}
// Number plates count the shelves without gaps
const numT = [];
function numTex(n) {
    if (!numT[n]) {
        const c = canvas(190, 105),
            g = c.getContext('2d'),
            l = g.createLinearGradient(0, 0, 190, 105);
        ['#e9c873', '#fbe7ab', '#d9b25a', '#f0d383'].forEach((k, i) => l.addColorStop(i / 3, k));
        g.fillStyle = l;
        g.fillRect(0, 0, 190, 105);
        g.strokeStyle = '#7a5518';
        g.lineWidth = 3;
        g.strokeRect(7, 7, 176, 91);
        for (const x of [20, 170]) circ(g, x, 53, 5, '#8a6424');
        g.textAlign = 'center';
        g.textBaseline = 'middle';
        g.font = '700 78px Georgia,serif';
        g.fillStyle = '#fff8';
        g.fillText(n, 95, 59);
        g.fillStyle = '#3d2704';
        g.fillText(n, 95, 57);
        numT[n] = tex(c);
    }
    return numT[n];
}
const slotXY = i => {
    const w = floor(i / N),
        c = i % N;
    return [-IW / 2 + 0.2 + c * 0.292, (w ? 0 : ROW + BT) + BT + 0.955];
};

/* ---------- Tapes ---------- */
const W = 1.05,
    H = 1.9,
    D = 0.275,
    sleeveGeo = box(W, H, D);
{
    const uv = sleeveGeo.attributes.uv,
        R = [
            [966, 1016],
            [FW, FW + SW],
            [966, 1016],
            [966, 1016],
            [0, FW],
            [FW + SW, WIDTH],
        ];
    R.forEach(([a, b], f) => {
        for (let i = 0; i < 4; i++) {
            const k = f * 4 + i;
            uv.setX(k, lerp(a, b, uv.getX(k)) / 1024);
        }
    });
    // The open side goes last, so that each sleeve needs only two drawing steps.
    const index = [...sleeveGeo.index.array];
    sleeveGeo.setIndex([...index.slice(0, 18), ...index.slice(24), ...index.slice(18, 24)]);
    sleeveGeo.clearGroups();
    sleeveGeo.addGroup(0, 30, 0);
    sleeveGeo.addGroup(30, 6, 1);
}
const shellGeo = rbox(0.98, 1.84, 0.235, 0.03, 2),
    black = mat('#17181b', 0.45),
    hole = mat('#050505', 1, { shadowSide: T.DoubleSide });
black.shadowSide = T.DoubleSide;
const faceGeo = new T.PlaneGeometry(0.94, 1.8),
    spineGeo = new T.PlaneGeometry(0.19, 1.5);
{
    const uv = spineGeo.attributes.uv;
    for (let i = 0; i < 4; i++) uv.setX(i, lerp(FW + 8, FW + SW - 8, uv.getX(i)) / 1024);
}
const faceTex = (() => {
    const c = canvas(300, 574),
        g = c.getContext('2d');
    rect(g, 0, 0, 300, 574, '#1b1c20');
    g.strokeStyle = '#2c2e34';
    g.lineWidth = 3;
    for (let i = 0; i < 9; i++) {
        g.strokeRect(258, 20 + i * 60, 30, 44);
    }
    g.fillStyle = '#e9e4d8';
    g.beginPath();
    g.roundRect(56, 196, 176, 182, 8);
    g.fill();
    ['#ff9f0a', '#ff385c', '#5e5ce6'].forEach((k, i) => rect(g, 76 + i * 14, 196, 14, 182, k));
    for (const y of [106, 468]) {
        g.fillStyle = '#3b342e';
        g.beginPath();
        g.roundRect(56, y - 72, 176, 144, 12);
        g.fill();
        circ(g, 144, y, y < 200 ? 66 : 48, '#1a120d');
        circ(g, 144, y, 34, '#ece9e2');
        g.save();
        g.translate(144, y);
        for (let i = 0; i < 6; i++) {
            g.rotate(PI / 3);
            rect(g, -4, -24, 8, 12, '#17181b');
        }
        circ(g, 0, 0, 14, '#17181b');
        g.restore();
        g.fillStyle = '#ffffff14';
        g.beginPath();
        g.moveTo(66, y - 68);
        g.lineTo(130, y - 68);
        g.lineTo(90, y + 68);
        g.lineTo(60, y + 68);
        g.fill();
    }
    return tex(c);
})();
const faceM = mat('#fff', 0.35, { map: faceTex });
const qShelf = new T.Quaternion().setFromAxisAngle(new T.Vector3(0, 1, 0), PI / 2);
// Lying in the VCR, spine to the front
const qDeck = new T.Quaternion().setFromRotationMatrix(
    new T.Matrix4().makeBasis(new T.Vector3(0, 0, -1), new T.Vector3(-1, 0, 0), new T.Vector3(0, 1, 0)),
);
const tapes = [];
// Covers are drawn when a tape comes into view. Only the newest ones stay in memory.
const blank = {},
    plain = color =>
        (blank[color] ??= (() => {
            const c = canvas(8, 8);
            rect(c.getContext('2d'), 0, 0, 8, 8, color);
            return tex(c);
        })());
const COVERS = 100;
let wanted = new Set(),
    loading = 0,
    coverClock = 0;
function dress(t) {
    const c = canvas(1024, AH);
    drawCover(c, t.info, t.pictures || {}, t.design);
    const n = tex(c),
        old = t.cover;
    n.onUpdate = () => {
        c.width = c.height = 0;
        n.onUpdate = null;
    };
    t.cover = n;
    t.mat.map = n;
    t.mat.needsUpdate = true;
    // Ready before the shelf turns, because covers on the back are not drawn.
    ren.initTexture(n);
    old?.dispose();
}
function undress(t) {
    t.cover?.dispose();
    t.cover = null;
    t.ready = false;
    t.mat.map = plain(lookOf(t.info).color);
}
async function decorate(t) {
    const turn = (t.turn = (t.turn || 0) + 1);
    loading++;
    try {
        if (t.info.hasDesign && t.design === undefined)
            t.design = await fetch(address('design', t.id, '?v=' + t.info.version))
                .then(r => (r.ok ? r.json() : null))
                .catch(() => null);
        const pictures = await loadPictures(t.info, t.design, address);
        if (t.turn != turn || t.gone) return;
        t.pictures = pictures;
        dress(t);
        t.pictures = null;
        t.ready = true;
    } finally {
        loading--;
    }
}
function want(t) {
    t.seen = ++coverClock;
    if (!t.cover && !t.ready) wanted.add(t);
}
function coverStep() {
    if (held || drag) return;
    for (const t of wanted) {
        wanted.delete(t);
        if (t.gone || t.cover) continue;
        if (!t.info.hasDesign || t.design) dress(t);
        later.add(t);
        break;
    }
    if (loading < 3)
        for (const t of later) {
            later.delete(t);
            if (!t.gone && !t.ready) decorate(t);
            break;
        }
    const have = tapes.filter(t => t.cover && !t.g.visible && t.state == 'shelf');
    if (tapes.length > COVERS && have.length > COVERS - 2 * SLOTS) {
        have.sort((a, b) => a.seen - b.seen);
        undress(have[0]);
    }
}
const later = new Set();
const mk = (info, i) => {
    const g = new T.Group(),
        m = new T.MeshStandardMaterial({ map: plain(lookOf(info).color), roughness: 0.55, shadowSide: T.DoubleSide });
    const sleeve = add(g, sleeveGeo, [m, hole]),
        shell = new T.Group();
    g.add(shell);
    add(shell, shellGeo, black);
    add(shell, faceGeo, faceM, 0, 0, 0.1185, false);
    const s = add(shell, spineGeo, m, -0.4915, 0, 0, false);
    s.rotation.y = -PI / 2;
    shell.visible = false;
    scene.add(g);
    const b = new C.Body({
        mass: 1,
        shape: new C.Box(new C.Vec3(W / 2, H / 2, D / 2)),
        linearDamping: 0.04,
        angularDamping: 0.12,
        sleepSpeedLimit: 0.35,
        sleepTimeLimit: 0.35,
    });
    const o = {
        info,
        id: info.id,
        mat: m,
        i,
        g,
        sleeve,
        shell,
        b,
        state: 'shelf',
        shelf: 0,
        slot: 0,
        pos: 0,
        hover: 0,
        lift: 0,
        seen: 0,
        get title() {
            return this.info.title;
        },
    };
    b.addEventListener('collide', e => {
        if (o.state != 'free' && o.state != 'held') return;
        const v = abs(e.contact.getImpactVelocityAlongNormal());
        if (v > 2) thud(clamp(v / 24, 0.06, 1), e.body.type == C.Body.STATIC);
    });
    sleeve.userData.t = shell.children[0].userData.t = o;
    return o;
};
const v3 = (x, y, z) => new T.Vector3(x, y, z);
const slotPos = i => {
    const [x, y] = slotXY(i);
    return v3(x, y, -0.68).add(shelf.position);
};
const join = t => {
    if (!t.b.world) world.addBody(t.b);
};
function fix(t) {
    join(t);
    t.b.type = C.Body.STATIC;
    t.b.mass = 0;
    t.b.updateMassProperties();
    t.b.velocity.setZero();
    t.b.angularVelocity.setZero();
    t.b.position.copy(t.g.position);
    t.b.quaternion.copy(t.g.quaternion);
    t.b.collisionFilterMask = -1;
    t.b.aabbNeedsUpdate = true;
}
function ghost(t) {
    if (t.b.world) world.removeBody(t.b);
}
function free(t, v) {
    join(t);
    t.g.visible = true;
    t.b.type = C.Body.DYNAMIC;
    t.b.mass = 1;
    t.b.updateMassProperties();
    t.b.position.copy(t.g.position);
    t.b.quaternion.copy(t.g.quaternion);
    t.b.velocity.set(...(v || [0, 0, 0]));
    t.b.angularVelocity.setZero();
    t.b.collisionFilterMask = -1;
    t.b.wakeUp();
}
function wakeAll() {
    for (const t of tapes) if (t.state == 'free') t.b.wakeUp();
}

/* ---------- Order: every tape always has exactly one place of its own (shelf and slot) ---------- */
let shelves = [],
    off = 0,
    vel = 0,
    goal = null,
    drag = null,
    docked = true,
    raw = 0,
    seen = 0,
    onDock = null,
    nextId = 1;
const mod = (a, n) => ((a % n) + n) % n,
    cur = () => shelves[mod(Math.round(off), shelves.length)];
const owner = (sh, k, not) => tapes.find(t => t != not && t.shelf == sh && t.slot == k);
const ORDER = [...Array(SLOTS).keys()].sort((a, b) => (a % N >= NORM) - (b % N >= NORM) || a - b);
const freeSlot = sh => ORDER.find(k => !owner(sh, k));
function assign(t, sh, k) {
    const o = owner(sh, k, t);
    if (o) {
        o.shelf = t.shelf;
        o.slot = t.slot;
    }
    t.shelf = sh;
    t.slot = k;
}
// Where missing recordings stood, in case their disk comes back.
let gone = {};
const state = () => ({
    v: 2,
    shelves: shelves.map(x => ({ ...x })),
    cur: cur().id,
    tapes: { ...gone, ...Object.fromEntries(tapes.map(t => [t.id, [t.shelf, t.slot, Math.round(t.pos)]])) },
});
let saveT,
    saved = '';
function save() {
    clearTimeout(saveT);
    saveT = setTimeout(saveNow, 300);
}
function saveNow() {
    clearTimeout(saveT);
    if (!shelves.length) return;
    const d = state(),
        k = JSON.stringify(d);
    if (k == saved) return;
    saved = k;
    send('save', { state: d });
}
/** Puts a tape into the first free place, starting with the given shelf. */
function place(t, first) {
    let s = [first, ...shelves].find(x => x && freeSlot(x.id) != null);
    if (!s) {
        s = { id: nextId++, name: '' };
        shelves.push(s);
    }
    t.shelf = -1;
    t.slot = freeSlot(s.id);
    t.shelf = s.id;
}
function restore(d) {
    shelves = d.shelves.map(x => ({ id: x.id, name: String(x.name ?? '').slice(0, 28) }));
    nextId = max(...shelves.map(x => x.id)) + 1;
    const ids = new Set(shelves.map(x => x.id)),
        taken = new Set();
    for (const t of tapes) t.shelf = -1;
    const rest = [];
    for (const t of tapes) {
        const e = d.tapes[t.id],
            k = e && e[0] + '/' + e[1];
        if (e?.[2] >= 0) t.pos = e[2];
        if (e && ids.has(e[0]) && e[1] >= 0 && e[1] < SLOTS && !taken.has(k)) {
            taken.add(k);
            t.shelf = e[0];
            t.slot = e[1];
        } else rest.push(t);
    }
    gone = {};
    const here = new Set(tapes.map(t => t.id));
    for (const id of Object.keys(d.tapes).slice(-2000)) if (!here.has(id)) gone[id] = d.tapes[id];
    off = raw = max(
        0,
        shelves.findIndex(x => x.id == d.cur),
    );
    for (const t of rest) place(t, shelves[off]);
}
const valid = d =>
    d?.v == 2 &&
    Array.isArray(d.shelves) &&
    d.shelves.length > 0 &&
    d.shelves.every(x => x?.id > 0) &&
    new Set(d.shelves.map(x => x.id)).size == d.shelves.length &&
    d.tapes &&
    typeof d.tapes == 'object';
function start() {
    for (const info of setup.tapes) tapes.push(mk(info, tapes.length));
    let d = setup.state;
    if (!valid(d)) {
        const n = max(1, Math.ceil(tapes.length / (2 * NORM)));
        d = {
            shelves: [...Array(n).keys()].map(i => ({ id: i + 1, name: i ? '' : tr('first') })),
            cur: 1,
            tapes: Object.fromEntries(
                tapes.map((t, i) => [t.id, [floor(i / (2 * NORM)) + 1, floor((i % (2 * NORM)) / NORM) * N + (i % NORM), 0]]),
            ),
        };
    }
    restore(d);
    for (const t of tapes) ghost(t);
}
const UP = v3(0, 1, 0),
    faceOf = id => faces.find(f => f.visible && f.userData.id == id);
// Turns both sides. Only the hidden one ever changes its content.
function placeFaces() {
    const n = shelves.length,
        b = floor(off + 1e-6);
    for (let j = 0; j < 2; j++) {
        const i = b + j,
            f = faces[mod(i, 2)],
            a = (i - off) * PI,
            sh = shelves[mod(i, n)];
        f.visible = n > 1 || j == (off - b > 0.5 ? 1 : 0);
        f.rotation.y = a;
        f.position.set(sin(a) * -PZ, 0, PZ + cos(a) * -PZ);
        f.userData.id = sh.id;
        const tx = plaque(sh),
            m = f.userData.text.material;
        if (m.map != tx) {
            m.map = tx;
            m.needsUpdate = true;
        }
        const nm = f.userData.num.material,
            nt = numTex(mod(i, n) + 1);
        if (nm.map != nt) {
            nm.map = nt;
            nm.needsUpdate = true;
        }
        const full = w => tapes.some(t => t.shelf == sh.id && floor(t.slot / N) == w && t.slot % N >= NORM);
        f.userData.deco.forEach((d, q) => {
            d[0].visible = q == (sh.id + 1) % 2 && !full(1);
            d[1].visible = q == (sh.id + 1) % 2 && !full(0);
        });
        f.updateWorldMatrix(true, false);
    }
    for (const t of tapes)
        if (t.state == 'shelf') {
            const f = faceOf(t.shelf);
            t.g.visible = !!f;
            if (f) {
                want(t);
                const [x, y] = slotXY(t.slot);
                t.g.position.set(x, y, -0.68 + t.lift * 0.24).applyMatrix4(f.matrixWorld);
                t.g.quaternion.setFromAxisAngle(UP, f.rotation.y).multiply(qShelf);
            }
        }
}
const inFront = t => docked && t.shelf == cur().id;
const drum = new C.Body({
    type: C.Body.KINEMATIC,
    shape: new C.Box(new C.Vec3(2.39, 2.36, 1.39)),
    position: new C.Vec3(0, -40, 0),
});
world.addBody(drum);
function undock() {
    if (!docked) return;
    docked = false;
    hover = null;
    tipOff();
    closeEdit();
    const c = shelf.position;
    for (const [b] of shelfB) b.collisionFilterMask = 0;
    for (const t of tapes) {
        if (t.state == 'shelf') ghost(t);
        else if (t.state == 'free') {
            const p = t.b.position;
            if (abs(p.x - c.x) < 2.5 && p.y > c.y && p.y < c.y + 4.7 && p.z < 0.15) home(t);
        }
    }
    drum.position.set(c.x, c.y + 2.36, PZ);
    wakeAll();
}
function dock() {
    const n = shelves.length;
    off = raw = mod(Math.round(off), n);
    vel = 0;
    goal = null;
    docked = true;
    drum.position.y = -40;
    drum.velocity.setZero();
    drum.angularVelocity.setZero();
    drum.aabbNeedsUpdate = true;
    for (const [b] of shelfB) b.collisionFilterMask = -1;
    for (const t of tapes)
        if (t.state == 'shelf' && [1, n - 1].includes(mod(shelves.findIndex(x => x.id == t.shelf) - off, n))) want(t);
    placeFaces();
    for (const t of tapes) if (t.state == 'shelf') t.shelf == cur().id ? fix(t) : ghost(t);
    wakeAll();
    const f = onDock;
    onDock = null;
    f?.();
    ui();
    save();
}
function turnTo(i, then) {
    if (drag) return;
    if (onDock) {
        return;
    }
    onDock = then || null;
    undock();
    goal = i;
    ui();
}
const spin = d => {
    if (shelves.length < 2) {
        nudge(d);
        return;
    }
    if (onDock) return;
    undock();
    goal = (goal ?? Math.round(off)) + d;
    ui();
};
function nudge(d) {
    undock();
    vel = d * 1.6;
    goal = Math.round(off);
    say(tr('needShelf'));
}
const snap = x => x - (0.86 * sin(2 * PI * x)) / (2 * PI); // Near every position the shelf noticeably holds on
function turnStep(dt) {
    if (docked) return;
    const o0 = off;
    if (drag) {
        let g;
        if (shelves.length < 2) {
            const c = Math.round(off),
                d = raw - c;
            g = c + 0.07 * Math.tanh(d * 2);
        } else g = snap(raw);
        off = lerp(off, g, 1 - Math.exp(-dt * 34));
        vel = lerp(vel, (off - o0) / max(dt, 0.001), 0.4);
    } else if (goal != null) {
        for (let i = 0; i < 4; i++) {
            const h = dt / 4,
                d = goal - off,
                w = abs(d) > 0.5 ? 15 : 23;
            vel += (clamp(d, -1.2, 1.2) * w * w - vel * 2 * 0.4 * w) * h;
            off += vel * h;
        }
        if (abs(goal - off) < 0.0012 && abs(vel) < 0.03) {
            dock();
            return;
        }
    }
    // A click for every position it passes
    const a = Math.round(off);
    if ((off - a) * (o0 - a) <= 0 && off != o0 && (a != seen || abs(vel) > 1.2)) {
        if (a != seen || performance.now() - latchT > 250) {
            latch(goal == a || drag ? 1 : 0.5);
            latchT = performance.now();
        }
        seen = a;
    }
    if (abs(off - seen) > 0.3) seen = null;
    const q = -off * PI,
        w = (-(off - o0) * PI) / dt;
    drum.quaternion.setFromAxisAngle(new C.Vec3(0, 1, 0), q);
    drum.angularVelocity.set(0, w, 0);
    drum.aabbNeedsUpdate = true;
    if (frame % 6 == 0) wakeAll();
}
let latchT = 0,
    bump = 0;
function latch(v) {
    bump = v;
    burst(95, 1.4, 0.2, 2.4 * v);
    burst(1900, 4, 0.045, 1.1 * v);
    burst(620, 3, 0.07, 0.9 * v, 0.035);
}
function addShelf() {
    if (shelves.length >= 99) {
        say(tr('shelfLimit'));
        return;
    }
    if (!docked || onDock) return;
    const i = mod(Math.round(off), shelves.length);
    shelves.splice(i + 1, 0, { id: nextId++, name: '' });
    turnTo(i + 1, () => {
        save();
        openEdit();
    });
}
let undo = null;
function removeShelf() {
    const n = shelves.length;
    if (n < 2 || !docked || onDock || player.busy) return;
    const i = mod(Math.round(off), n),
        sh = shelves[i],
        mine = tapes.filter(t => t.shelf == sh.id),
        room = (n - 1) * SLOTS - (tapes.length - mine.length);
    if (room < mine.length) {
        say(tr('noRoom'));
        return;
    }
    const before = state();
    turnTo(i + 1, () => {
        const to = shelves[mod(i + 1, n)];
        shelves.splice(i, 1);
        off = raw = shelves.indexOf(to);
        const come = [];
        for (const t of mine) {
            const s = [to, ...shelves].find(x => freeSlot(x.id) != null),
                k = freeSlot(s.id);
            t.shelf = s.id;
            t.slot = k;
            if (s == to && t.state == 'shelf') come.push(t);
        }
        placeFaces();
        for (const t of tapes) if (t.state == 'shelf') t.shelf == to.id ? fix(t) : ghost(t);
        come.forEach((t, j) => {
            t.state = 'anim';
            ghost(t);
            t.g.visible = false;
            setTimeout(
                () => {
                    t.g.visible = true;
                    const p = slotPos(t.slot);
                    t.g.position.set(p.x + 1.5, p.y + 5.5, 2.6);
                    t.g.quaternion.copy(qShelf);
                    home(t);
                },
                120 + j * 70,
            );
        });
        undo = before;
        say(tr('removed', mine.length), 9000, () => {
            if (!undo || !docked || onDock || tapes.some(t => t.state == 'anim')) {
                say(tr('again'));
                return;
            }
            const d = undo,
                here = cur().id;
            undo = null;
            const pos = tapes.map(t => t.pos);
            restore(d);
            tapes.forEach((t, j) => (t.pos = pos[j]));
            off = raw = shelves.findIndex(x => x.id == here);
            placeFaces();
            note = '';
            turnTo(shelves.findIndex(x => x.id == d.cur));
        });
        save();
    });
}
// Writing on the plaque
let editing = null;
const ed = $('plate');
function openEdit() {
    if (!docked || full) return;
    editing = cur();
    ed.value = editing.name;
    ed.classList.remove('off');
    placeEdit();
    ed.focus({ preventScroll: true });
    ed.select();
}
function placeEdit() {
    if (!editing) return;
    const f = faceOf(editing.id);
    if (!f) return;
    const a = v3(-1.3, ROW * 2 + BT * 3 + 0.25, 0)
            .applyMatrix4(f.matrixWorld)
            .project(cam),
        b = v3(1.3, ROW * 2 + BT * 3 + 0.25, 0)
            .applyMatrix4(f.matrixWorld)
            .project(cam),
        w = max(210, ((b.x - a.x) / 2) * innerWidth + 8),
        x = ((a.x + b.x) / 4 + 0.5) * innerWidth,
        y = ((1 - (a.y + b.y) / 2) / 2) * innerHeight;
    ed.style.width = w + 'px';
    ed.style.left = clamp(x - w / 2, 8, innerWidth - w - 8) + 'px';
    ed.style.top = max(4, y - 22) + 'px';
}
function closeEdit() {
    if (!editing) return;
    editing = null;
    ed.classList.add('off');
    ed.blur();
    save();
}
ed.oninput = () => {
    if (editing) {
        editing.name = ed.value;
        plaque(editing);
        save();
    }
};
ed.onblur = closeEdit;
ed.onkeydown = e => {
    e.stopPropagation();
    if (e.key == 'Enter' || e.key == 'Escape') closeEdit();
};
function toSlot(t) {
    t.g.position.copy(slotPos(t.slot));
    t.g.quaternion.copy(qShelf);
    t.state = 'shelf';
    fix(t);
}

/* ---------- VCR ---------- */
const deck = new T.Group();
scene.add(deck);
const VW = 3.9,
    VH = 0.95,
    VZ = 1.4,
    SX = -0.72,
    SY = 0.6;
add(deck, rbox(VW, VH - 0.1, 2.6, 0.05), mat('#24262b', 0.5), 0, VH / 2 + 0.03, 0.05);
add(deck, rbox(VW, VH - 0.12, 0.1, 0.03), mat('#c9ccd1', 0.32, { metalness: 0.55 }), 0, VH / 2 + 0.02, VZ - 0.06);
add(deck, box(VW - 0.1, 0.3, 0.02), mat('#111317', 0.25), 0, 0.22, VZ, false);
for (const x of [-1.6, 1.6]) for (const z of [-1, 1.1]) add(deck, cyl(0.14, 0.09), black, x, 0.045, z);
add(deck, box(2.12, 0.42, 0.03), mat('#0b0c0e', 0.5), SX, SY, VZ - 0.015, false);
const flap = new T.Group();
flap.position.set(SX, SY + 0.17, VZ + 0.012);
deck.add(flap);
add(flap, rbox(2, 0.34, 0.025, 0.01, 2), mat('#34373d', 0.35, { metalness: 0.3 }), 0, -0.17, 0, false);
add(flap, box(1.2, 0.012, 0.03), mat('#8c9097', 0.3), 0, -0.27, 0, false);
const slotGlow = add(
    deck,
    new T.PlaneGeometry(2.3, 0.6),
    new T.MeshBasicMaterial({
        color: '#ffb52e',
        transparent: true,
        opacity: 0,
        depthWrite: false,
        blending: T.AdditiveBlending,
        map: (() => {
            const c = canvas(256, 64),
                g = c.getContext('2d');
            g.shadowColor = '#fff';
            g.shadowBlur = 9;
            g.strokeStyle = '#fff';
            g.lineWidth = 4;
            g.beginPath();
            g.roundRect(12, 9, 232, 46, 6);
            g.stroke();
            g.stroke();
            return tex(c);
        })(),
    }),
    SX,
    SY,
    VZ + 0.04,
    false,
);
const dispC = canvas(384, 112),
    dispT = tex(dispC);
add(
    deck,
    new T.PlaneGeometry(1.36, 0.4),
    new T.MeshBasicMaterial({ map: dispT, toneMapped: false }),
    1.12,
    SY,
    VZ + 0.002,
    false,
);
const btnM = mat('#e4e6e9', 0.35, { metalness: 0.3 }),
    redM = mat('#e2372f', 0.4);
const vcrBtn = {};
[
    ['ej', -1.5],
    ['rew', -0.95],
    ['play', -0.4],
    ['ffw', 0.15],
].forEach(([k, x]) => {
    const b = add(deck, rbox(0.42, 0.13, 0.08, 0.025, 2), k == 'ej' ? redM : btnM, x, 0.22, VZ + 0.03);
    b.userData.k = k;
    vcrBtn[k] = b;
    const c = canvas(64, 40),
        g = c.getContext('2d');
    g.fillStyle = '#fff';
    ({
        ej() {
            poly(g, '#fff', [32, 4], [52, 22], [12, 22]);
            rect(g, 12, 27, 40, 7, '#fff');
        },
        rew() {
            poly(g, '#fff', [32, 6], [32, 34], [10, 20]);
            poly(g, '#fff', [54, 6], [54, 34], [32, 20]);
        },
        play() {
            poly(g, '#fff', [20, 4], [20, 36], [48, 20]);
        },
        ffw() {
            poly(g, '#fff', [10, 6], [10, 34], [32, 20]);
            poly(g, '#fff', [32, 6], [32, 34], [54, 20]);
        },
    })[k]();
    const p = add(
        b,
        new T.PlaneGeometry(0.15, 0.094),
        new T.MeshBasicMaterial({ map: tex(c), transparent: true, color: k == 'ej' ? '#fff' : '#23262b' }),
        0,
        0,
        0.0412,
        false,
    );
});
/* ---------- Tube television ---------- */
const tv = new T.Group();
deck.add(tv);
tv.position.set(0, VH, -0.05);
const TW = 3.75,
    TH = 2.95,
    SWI = 2.72,
    SHI = 2.04,
    scx = -0.36,
    scy = TH / 2 + 0.02,
    tvM = mat('#d4432a', 0.3);
{
    const s = new T.Shape(),
        rr = (p, x, y, w, h, r) => {
            p.moveTo(x + r, y);
            p.lineTo(x + w - r, y);
            p.quadraticCurveTo(x + w, y, x + w, y + r);
            p.lineTo(x + w, y + h - r);
            p.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
            p.lineTo(x + r, y + h);
            p.quadraticCurveTo(x, y + h, x, y + h - r);
            p.lineTo(x, y + r);
            p.quadraticCurveTo(x, y, x + r, y);
        };
    rr(s, -TW / 2, 0.1, TW, TH - 0.1, 0.3);
    const h = new T.Path();
    rr(h, scx - SWI / 2 - 0.1, scy - SHI / 2 - 0.1, SWI + 0.2, SHI + 0.2, 0.26);
    s.holes.push(h);
    add(
        tv,
        new T.ExtrudeGeometry(s, {
            depth: 0.3,
            bevelEnabled: true,
            bevelSize: 0.05,
            bevelThickness: 0.05,
            bevelSegments: 5,
            curveSegments: 14,
        }),
        tvM,
        0,
        0,
        0.85,
    );
    add(tv, rbox(TW - 0.02, TH - 0.1, 1.1, 0.3, 5), tvM, 0, TH / 2 + 0.05, 0.25);
    const bk = add(tv, rbox(TW - 0.8, TH - 0.7, 1.1, 0.3, 4), mat('#2a2523', 0.7), 0, TH / 2, -0.55);
    const f = new T.Shape();
    rr(f, scx - SWI / 2 - 0.12, scy - SHI / 2 - 0.12, SWI + 0.24, SHI + 0.24, 0.28);
    const h2 = new T.Path();
    rr(h2, scx - SWI / 2 + 0.03, scy - SHI / 2 + 0.03, SWI - 0.06, SHI - 0.06, 0.2);
    f.holes.push(h2);
    add(
        tv,
        new T.ExtrudeGeometry(f, {
            depth: 0.08,
            bevelEnabled: true,
            bevelSize: 0.04,
            bevelThickness: 0.05,
            bevelSegments: 4,
            curveSegments: 12,
        }),
        mat('#141416', 0.35),
        0,
        0,
        1.06,
    );
    const px = 1.44;
    add(tv, rbox(0.62, SHI + 0.2, 0.04, 0.05, 2), mat('#3b3a40', 0.45), px, scy, 1.2, false);
    for (const [y, r] of [
        [0.72, 0.2],
        [0.18, 0.2],
    ]) {
        const k = add(tv, cyl(r, 0.16, 40, r * 0.88), mat('#d9d4c8', 0.3, { metalness: 0.4 }), px, scy + y, 1.29);
        k.rotation.x = PI / 2;
        const n = add(tv, box(0.04, r * 1.5, 0.05), mat('#2a2a2d', 0.5), px, scy + y, 1.38);
        n.rotation.z = y > 0.5 ? -0.5 : 0.4;
    }
    for (let i = 0; i < 8; i++) add(tv, box(0.42, 0.035, 0.03), mat('#050506', 0.9), px, scy - 0.28 - i * 0.085, 1.215, false);
    for (const x of [-1.3, 1.3]) add(tv, cyl(0.12, 0.12), black, x, 0.05, 0.6);
    const base = add(tv, cyl(0.24, 0.1, 40, 0.17), mat('#1c1c1f', 0.4), 0, TH + 0.08, 0.2);
    for (const s of [-1, 1]) {
        const a = add(tv, cyl(0.018, 1.25, 8), mat('#c8ccd2', 0.2, { metalness: 0.9 }), s * 0.42, TH + 0.52, 0.2);
        a.rotation.z = -s * 0.72;
        const e = add(tv, new T.SphereGeometry(0.04, 12, 10), a.material, s * 0.83, TH + 0.99, 0.2);
    }
}
const VERT =
    'varying vec2 vUv;varying vec3 vN;void main(){vUv=uv;vN=normalize(normalMatrix*normal);gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}';
const FRAG = `varying vec2 vUv;varying vec3 vN;uniform sampler2D tex;uniform float time,power,noise,curve,full,asp,lines,fade;
float h(vec2 p){return fract(sin(dot(p,vec2(12.9898,78.233)))*43758.5453);}
float rb(vec2 p,vec2 b,float r){vec2 q=abs(p)-b+r;return length(max(q,0.))+min(max(q.x,q.y),0.)-r;}
vec3 pic(vec2 u){float l=floor(u.y*288.);float tr=noise*step(.86,h(vec2(floor(u.y*26.),floor(time*9.))));u.x+=(h(vec2(l,floor(time*25.)))-.5)*(.0022+.05*noise)+tr*.05*sin(time*31.);
 vec3 c;c.r=texture2D(tex,u+vec2(.0022,0.)).r;c.g=texture2D(tex,u).g;c.b=texture2D(tex,u-vec2(.0026,0.)).b;c+=.35*max(vec3(0.),texture2D(tex,u-vec2(.008,0.)).rgb-.55);
 float n=h(floor(u*vec2(360.,288.))+fract(time)*91.);float band=smoothstep(.035,.0,abs(u.y-.03-.02*h(vec2(floor(time*20.),1.))));c=mix(c,vec3(n),clamp(.045+noise*.75+band*.3+tr*.5,0.,1.));return c;}
void main(){vec2 p=vUv*2.-1.;if(full>.5){p.x*=max(asp/1.3333,1.);p.y*=max(1.3333/asp,1.);p*=1.045;}
 vec2 c=p*(1.+curve*vec2(p.y*p.y,p.x*p.x));float d=rb(vec2(c.x*1.3333,c.y),vec2(1.3333,1.),full>.5?.05+curve*.9:.13);
 float on=smoothstep(.0,.45,power),wide=smoothstep(.35,1.,power);vec2 s=vec2(mix(.02,1.,on),mix(.006,1.,wide));vec2 q=c/s;
 vec2 u=clamp(q*.5+.5,0.,1.);vec3 col=pic(u);col*=1.-lines*.42*(1.-smoothstep(.22,.5,fwidth(u.y*288.)))*(.5+.5*cos(u.y*288.*6.28318));col*=1.12;
 col+=(1.-wide)*step(.001,power)*2.5;col*=step(max(abs(q.x),abs(q.y)),1.)*step(.001,power);
 float vg=1.-.34*pow(length(c*vec2(.72,.78)),3.);col*=vg;
 vec3 glass=vec3(.018,.022,.024)+.05*smoothstep(.55,.0,length(c-vec2(-.55,.62)))*(full>.5?.5:1.);col+=glass;
 float m=smoothstep(.004,-.01,d);vec3 rim=vec3(.006,.007,.008);if(full>.5){vec2 e=clamp(c,-.97,.97)*.5+.5;vec3 r=(texture2D(tex,e).rgb+texture2D(tex,mix(e,vec2(.5),.12)).rgb)*.5;rim+=r*.075*smoothstep(.1,.012,d)*smoothstep(.0,.014,d)*wide;}
 gl_FragColor=vec4(mix(rim,col,m),fade);
 #include <colorspace_fragment>
}`;
const vid = canvas(768, 576),
    vg = vid.getContext('2d'),
    vidT = tex(vid);
vidT.generateMipmaps = false;
vidT.minFilter = T.LinearFilter;
const crt = (full, curve, lines) =>
    new T.ShaderMaterial({
        vertexShader: VERT,
        fragmentShader: FRAG,
        toneMapped: false,
        uniforms: {
            tex: { value: vidT },
            time: { value: 0 },
            power: { value: 0 },
            noise: { value: 0 },
            curve: { value: curve },
            full: { value: full },
            asp: { value: 1.6 },
            lines: { value: lines },
            fade: { value: 1 },
        },
        transparent: !!full,
        depthTest: !full,
    });
const scrM = crt(0, 0.035, 0.55),
    fullM = crt(1, 0.05, 0.8);
const sg = new T.PlaneGeometry(SWI, SHI, 32, 24);
{
    const p = sg.attributes.position;
    for (let i = 0; i < p.count; i++) {
        const x = (p.getX(i) / SWI) * 2,
            y = (p.getY(i) / SHI) * 2;
        p.setZ(i, 0.13 * (1 - x * x * 0.55) * (1 - y * y * 0.55));
    }
    sg.computeVertexNormals();
}
const screen = add(tv, sg, scrM, scx, scy, 1.03, false);
const fsScene = new T.Scene(),
    fsCam = new T.OrthographicCamera(-1, 1, 1, -1, 0, 2);
fsCam.position.z = 1;
fsScene.add(new T.Mesh(new T.PlaneGeometry(2, 2), fullM));
const deckB = [
    [solid(VW, VH, 2.6, 0, 0, 0), 0, VH / 2, 0.1],
    [solid(TW, TH, 2.2, 0, 0, 0), 0, VH + TH / 2, 0],
];
const standB = solid(W, H, D, 0, -20, 0);
let stand = v3(0, 0, 0);
const qStand = new T.Quaternion().setFromEuler(new T.Euler(-0.13, 0.24, 0));

/* ---------- Side by side, or on top of each other in a narrow window ---------- */
let tall = null,
    cx = 0,
    base = {};
function layout() {
    const w = innerWidth,
        h = innerHeight,
        a = w / h;
    const dpr = min(devicePixelRatio || 1, 2);
    ren.setPixelRatio(max(min(dpr, 1), dpr * LEVELS[level].pixels));
    ren.setSize(w, h, false);
    cam.aspect = a;
    fullM.uniforms.asp.value = a;
    const t = a < 1.05;
    if (t !== tall) {
        tall = t;
        shelf.position.set(t ? 0 : -3.05, t ? 5.45 : 0, 0);
        deck.position.set(t ? 0.62 : 2.95, 0, 0);
        stand = v3(t ? -2.15 : 0.17, 0.955, 0.75);
        buildWall(t ? 6 : 1.1);
        for (const [b, x, y, z] of shelfB) {
            b.position.set(x + shelf.position.x, y + shelf.position.y, z);
            b.aabbNeedsUpdate = true;
        }
        for (const [b, x, y, z] of deckB) {
            b.position.set(x + deck.position.x, y, z);
            b.aabbNeedsUpdate = true;
        }
        glow.position.set(deck.position.x + scx, 2.5, 2.6);
        key.position.set(t ? -4 : -5, t ? 17 : 13, 12);
        key.intensity = t ? 900 : 620;
        key.target.position.set(0, t ? 4.4 : 1.6, 0);
        placeFaces();
        for (const o of tapes) if (o.state == 'shelf' && inFront(o)) fix(o);
        if (!docked) drum.position.set(shelf.position.x, shelf.position.y + 2.36, PZ);
        if (player.tape) {
            player.tape.sleeve.position.copy(stand);
            standB.position.copy(stand);
        }
        if (player.out) player.out.g.position.copy(slotWorld(0.42));
    }
    const hw = t ? 3.05 : 5.95,
        lo = t ? -3.1 : -1.2,
        hi = t ? 11.7 : 5.8,
        tn = Math.tan((cam.fov * PI) / 360),
        dist = max((hi - lo) / 2 / tn, hw / tn / a) + 0.7;
    const my = (hi + lo) / 2;
    base = { p: v3(0, my + (t ? 2.6 : 1.75), dist), t: v3(0, my - (t ? 0 : 0.12), 0) };
    borders();
}
const slotWorld = z => v3(deck.position.x + SX, SY, VZ + z);

/* ---------- Sounds, all of them computed ---------- */
let ac,
    mute = settings.muted,
    motor;
const audio = () => {
    if (!ac) {
        try {
            ac = new AudioContext();
        } catch {}
    }
    ac?.state == 'suspended' && ac.resume().catch(() => {});
};
let nb;
const noiseBuf = () => {
    if (!nb) {
        nb = ac.createBuffer(1, ac.sampleRate, ac.sampleRate);
        const d = nb.getChannelData(0);
        for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
    }
    return nb;
};
function burst(f, q, len, vol, when = 0) {
    if (!ac || mute || ac.state != 'running') return;
    const t = ac.currentTime + when,
        s = ac.createBufferSource(),
        b = ac.createBiquadFilter(),
        g = ac.createGain();
    s.buffer = noiseBuf();
    b.type = 'bandpass';
    b.frequency.value = f;
    b.Q.value = q;
    g.gain.setValueAtTime(vol, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + len);
    s.connect(b).connect(g).connect(ac.destination);
    s.start(t, Math.random() * 0.5, len);
}
let lastThud = 0;
function thud(v, hard) {
    const n = performance.now();
    if (n - lastThud < 45) return;
    lastThud = n;
    burst(190 + 90 * v, 1.6, 0.13, 1.7 * v);
    burst(hard ? 1500 : 900, 2.2, 0.05, 0.55 * v);
}
const clack = () => {
    burst(1300, 3, 0.05, 0.7);
    burst(260, 2, 0.12, 0.9, 0.04);
};
function whirr(on, f = 170, vol = 0.025) {
    if (motor) {
        motor.g.gain.setTargetAtTime(0, ac.currentTime, 0.08);
        motor.o.stop(ac.currentTime + 0.5);
        motor = null;
    }
    if (on && ac && !mute && ac.state == 'running') {
        const o = ac.createOscillator(),
            g = ac.createGain(),
            l = ac.createBiquadFilter();
        o.type = 'sawtooth';
        o.frequency.value = f;
        l.frequency.value = f * 4;
        g.gain.value = 0;
        g.gain.setTargetAtTime(vol, ac.currentTime, 0.08);
        o.connect(l).connect(g).connect(ac.destination);
        o.start();
        motor = { o, g };
    }
}

/* ---------- What happens in the VCR ---------- */
const tweens = new Set();
const tween = (d, fn, e = ease) => new Promise(r => tweens.add({ t: 0, d, fn, e, r }));
const player = { tape: null, out: null, busy: false, mode: 'stop', power: 0, on: 0, noise: 0, blue: 0 };
const fmt = s => {
    s = max(0, floor(s));
    return `${floor(s / 3600)}:${String(floor(s / 60) % 60).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`;
};
// The film itself is played by a hidden video element; its picture ends up on the tube.
async function openFilm(t) {
    closeFilm(t);
    const v = document.createElement('video');
    t.own = v;
    const next = () => {
        filmPicture++;
        if (t.own == v) v.requestVideoFrameCallback?.(next);
    };
    v.requestVideoFrameCallback?.(next);
    v.addEventListener('seeked', () => filmPicture++);
    v.playsInline = true;
    v.preload = 'auto';
    v.src = address('video', t.id);
    const heard = (name, ms) =>
        new Promise((yes, no) => {
            v.addEventListener(name, yes, { once: true });
            v.addEventListener('error', no, { once: true });
            setTimeout(no, ms);
        });
    try {
        v.load();
        await heard('loadeddata', 30000);
        if (!v.videoWidth) throw 0;
        if (!isFinite(v.duration) || t.pos > v.duration - 3) t.pos = 0;
        if (t.pos > 0.5) {
            v.currentTime = t.pos;
            await heard('seeked', 15000);
        }
        return t.own == v;
    } catch {
        if (t.own == v) closeFilm(t);
        return false;
    }
}
function closeFilm(t) {
    const v = t.own;
    if (!v) return;
    t.own = null;
    v.pause();
    v.removeAttribute('src');
    v.load();
    save();
}
async function sleeveTo(t) {
    // The sleeve waits next to the VCR
    const s = t.sleeve;
    scene.attach(s);
    const p = s.position.clone(),
        q = s.quaternion.clone(),
        mid = p
            .clone()
            .lerp(stand, 0.5)
            .add(v3(0, 0.5, 1));
    await tween(0.55, k => {
        s.position
            .copy(p)
            .multiplyScalar((1 - k) ** 2)
            .addScaledVector(mid, 2 * k * (1 - k))
            .addScaledVector(stand, k * k);
        s.quaternion.slerpQuaternions(q, qStand, k);
    });
    standB.position.copy(stand);
    standB.quaternion.copy(qStand);
    standB.aabbNeedsUpdate = true;
    wakeAll();
    thud(0.12);
}
async function sleeveBack(t) {
    standB.position.y = -20;
    standB.aabbNeedsUpdate = true;
    const s = t.sleeve;
    t.g.attach(s);
    const p = s.position.clone(),
        q = s.quaternion.clone(),
        z = v3(0, 0, 0),
        i = new T.Quaternion(),
        a = v3(0, 2, 0);
    await tween(0.22, k => {
        s.position.lerpVectors(p, a, k);
        s.quaternion.slerpQuaternions(q, i, k);
    });
    await tween(0.16, k => s.position.lerpVectors(a, z, k));
    s.position.set(0, 0, 0);
    s.quaternion.identity();
    t.shell.visible = false;
}
async function insert(t) {
    if (player.busy) {
        // The VCR has started something else in the meantime.
        t.state = 'free';
        free(t);
        return;
    }
    player.busy = true;
    t.state = 'anim';
    ghost(t);
    const film = openFilm(t);
    ui();
    const g = t.g,
        p = g.position.clone(),
        q = g.quaternion.clone(),
        pre = slotWorld(0.95);
    if (player.tape || player.out) {
        tween(0.25, k => {
            g.position.lerpVectors(p, pre.clone().add(v3(0, 1.1, 0.5)), k);
            g.quaternion.slerpQuaternions(q, qDeck, k);
        });
        await eject();
        const o = player.out;
        player.out = null;
        await pullOut(o);
        o.state = 'free';
        free(o, [-3, 3, 9]);
        p.copy(g.position);
        q.copy(g.quaternion);
    }
    await tween(0.2, k => {
        g.position.lerpVectors(p, pre, k);
        g.quaternion.slerpQuaternions(q, qDeck, k);
    });
    t.shell.visible = true;
    await tween(0.26, k => t.sleeve.position.set(0, 2.05 * k, 0));
    sleeveTo(t);
    tween(0.18, k => (flap.rotation.x = -1.45 * k));
    clack();
    await tween(0.32, k => g.position.copy(slotWorld(lerp(0.95, 0.28, k))));
    whirr(1, 95, 0.05);
    await tween(
        0.6,
        k => g.position.copy(slotWorld(lerp(0.28, -0.62, k))),
        k => k,
    );
    g.visible = false;
    clack();
    tween(0.16, k => (flap.rotation.x = -1.45 * (1 - k)));
    t.state = 'deck';
    player.tape = t;
    player.on = 1;
    player.blue = 1;
    player.noise = 0.5;
    ui();
    await tween(0.9, () => {});
    whirr(0);
    if (!(await film)) {
        player.busy = false;
        armed = null;
        if (player.tape == t) {
            player.busy = true;
            await eject();
            player.busy = false;
        }
        if (!t.gone) say(tr('broken', t.title), 7000);
        ui();
        return;
    }
    burst(3000, 1, 0.25, 0.1);
    player.blue = 0;
    player.noise = 1;
    player.mode = 'play';
    player.busy = false;
    armed = t;
    idle = 0;
    ui();
    tween(1.3, k => (player.noise = 1 - k));
}
async function eject() {
    const t = player.tape;
    if (!t) return;
    if (full) leave();
    closeFilm(t);
    player.mode = 'stop';
    player.tape = null;
    player.blue = 1;
    t.state = 'anim';
    ui();
    clack();
    whirr(1, 95, 0.05);
    t.g.visible = true;
    t.shell.visible = true;
    tween(0.18, k => (flap.rotation.x = -1.45 * k));
    await tween(
        0.6,
        k => t.g.position.copy(slotWorld(lerp(-0.62, 0.42, k))),
        k => k,
    );
    whirr(0);
    clack();
    player.on = 0;
    t.state = 'out';
    player.out = t;
    t.b.collisionFilterMask = 0;
    ui();
}
async function pullOut(t) {
    const p = t.g.position.clone();
    sleeveBack(t);
    tween(0.2, k => (flap.rotation.x = -1.45 * (1 - k)));
    await tween(0.2, k => t.g.position.set(p.x, p.y, lerp(p.z, VZ + 1.1, k)));
}
async function home(t, slot) {
    if (slot != null) assign(t, cur().id, slot);
    t.state = 'anim';
    ghost(t);
    const p = t.g.position.clone(),
        q = t.g.quaternion.clone();
    if (!inFront(t)) {
        const e = p.clone().add(v3(0, 12, 0));
        await tween(
            0.5,
            k => t.g.position.lerpVectors(p, e, k),
            k => k * k,
        );
        t.state = 'shelf';
        ghost(t);
        placeFaces();
        if (inFront(t)) fix(t);
        save();
        return;
    }
    const e = slotPos(t.slot),
        f = e.clone().add(v3(0, 0, 1.75)),
        up = v3(0, p.distanceTo(f) * 0.12, 0.4);
    await tween(clamp(p.distanceTo(f) * 0.09, 0.16, 0.5), k => {
        t.g.position.lerpVectors(p, f, k).addScaledVector(up, 4 * k * (1 - k));
        t.g.quaternion.slerpQuaternions(q, qShelf, k);
    });
    await tween(0.2, k => {
        if (docked) t.g.position.lerpVectors(f, e, k);
    });
    t.state = 'shelf';
    placeFaces();
    inFront(t) ? fix(t) : ghost(t);
    thud(0.18);
    save();
}
const deckAct = {
    ej() {
        if (player.tape && !player.busy) {
            player.busy = true;
            eject().then(() => {
                player.busy = false;
                ui();
            });
        }
    },
    play() {
        if (!player.tape || player.busy) return;
        player.mode = player.mode == 'play' ? 'pause' : 'play';
        clack();
        whirr(0);
        ui();
    },
    rew() {
        spool('rew');
    },
    ffw() {
        spool('ffw');
    },
};
function spool(m) {
    if (!player.tape || player.busy) return;
    player.mode = player.mode == m ? 'play' : m;
    clack();
    whirr(player.mode == m, 240, 0.03);
    ui();
}

/* ---------- Mouse: grab, hang, drop ---------- */
const ray = new T.Raycaster(),
    mp = new T.Vector2(9, 9),
    hit = v3(0, 0, 0),
    target = v3(0, 0, 0);
let held = null,
    hover = null,
    picked = false,
    dropped = false;
const planeV = new T.Plane(v3(0, 0, 1), -2.5),
    planeH = new T.Plane(v3(0, 1, 0), -0.72);
const point = e => {
    mp.set(clamp((e.clientX / innerWidth) * 2 - 1, -1, 1), clamp(1 - (e.clientY / innerHeight) * 2, -1, 1));
    ray.setFromCamera(mp, cam);
};
const atZ = z => {
    const r = ray.ray,
        k = (z - r.origin.z) / r.direction.z;
    return r.origin.clone().addScaledVector(r.direction, k);
};
function aim() {
    if (!ray.ray.intersectPlane(planeV, target) || target.y < 0.72) ray.ray.intersectPlane(planeH, target);
    for (const [i, m] of [
        [0, 0.5],
        [1, 0.5],
        [3, 0.14],
    ]) {
        const q = frus.planes[i],
            d = q.distanceToPoint(target);
        if (d < m) target.addScaledVector(q.normal, m - d);
    }
    target.y = max(target.y, 0.3);
    target.z = clamp(target.z, 0, wf.position.z - 0.1);
}
function pick() {
    const L = [];
    for (const t of tapes)
        if (t.g.visible && (['free', 'out'].includes(t.state) || (t.state == 'shelf' && docked)))
            L.push(t.sleeve.parent == t.g ? t.sleeve : t.shell.children[0]);
    if (player.tape && player.tape.sleeve.parent == scene) L.push(player.tape.sleeve);
    L.push(screen, ...Object.values(vcrBtn));
    for (const o of deck.children) if (o.isMesh) L.push(o);
    const S = [disc];
    for (const f of faces) if (f.visible) f.traverseVisible(o => o.isMesh && S.push(o));
    return ray.intersectObjects(L.concat(S), false)[0];
}
function overDeck() {
    const p = atZ(VZ),
        x = p.x - deck.position.x - SX;
    return abs(x) < 1.75 && p.y > -0.05 && p.y < 1.3;
}
function nearSlot() {
    if (!docked) return null;
    const p = atZ(0),
        id = cur().id,
        has = i => tapes.some(t => t.shelf == id && t.slot == i && t.state != 'free' && t != held?.t),
        fullRow = w => {
            for (let c = 0; c < NORM; c++) if (!has(w * N + c)) return false;
            return true;
        };
    let b = null,
        bd = 0.24;
    for (let i = 0; i < SLOTS; i++) {
        if (has(i) || (i % N >= NORM && !fullRow(floor(i / N)))) continue;
        const s = slotPos(i);
        if (abs(p.y - s.y) > 1) continue;
        const d = abs(p.x - s.x);
        if (d < bd) {
            bd = d;
            b = i;
        }
    }
    return b;
}
const slotMark = add(
    scene,
    box(0.3, 1.95, 0.02),
    new T.MeshBasicMaterial({ color: '#ffb52e', transparent: true, opacity: 0, depthWrite: false }),
    0,
    0,
    0,
    false,
);
slotMark.castShadow = slotMark.receiveShadow = false;
el.addEventListener('pointerdown', e => {
    if (auto) {
        skip();
        return;
    }
    if (e.button || e.ctrlKey || held || full || moving || drag) return;
    audio();
    closeEdit();
    point(e);
    const h = pick(),
        t = h?.object.userData.t;
    if (h?.object.userData.k) {
        const b = h.object;
        b.position.z -= 0.03;
        setTimeout(() => (b.position.z += 0.03), 140);
        deckAct[b.userData.k]();
        return;
    }
    if (h?.object == screen) {
        if (player.tape && !player.busy) enter();
        return;
    }
    if (h?.object.userData.turn) {
        if (onDock || editing) return;
        drag = {
            id: e.pointerId,
            x: e.clientX,
            y: e.clientY,
            raw: docked ? Math.round(off) : off,
            px: shelfPx(),
            pl: h.object.userData.plaque,
            moved: false,
            at: performance.now(),
            v: 0,
            lx: e.clientX,
        };
        raw = drag.raw;
        try {
            el.setPointerCapture(e.pointerId);
        } catch {}
        el.style.cursor = 'grabbing';
        tipOff();
        return;
    }
    if (t && choosing) {
        choosing = false;
        design(t);
        return;
    }
    if (!t || t.state == 'deck' || (t.state == 'out' && player.busy)) return;
    try {
        el.setPointerCapture(e.pointerId);
    } catch {}
    aim();
    const l = t.g.worldToLocal(h.point.clone());
    held = {
        t,
        piv: new C.Vec3(
            clamp(l.x * 0.35, -0.2, 0.2),
            (l.y < -0.05 && t.state == 'free' ? -1 : 1) * clamp(abs(l.y), 0.5, 0.86),
            clamp(l.z, -D / 2, D / 2) * 0.3,
        ),
        id: e.pointerId,
        from: t.state == 'shelf' ? t.slot : null,
        away: t.state != 'shelf',
        dwell: 0,
        align: 0,
        up: false,
        start: performance.now(),
    };
    picked = true;
    tipOff();
    const was = t.state,
        hh = held;
    if (was == 'shelf') {
        t.state = 'pull';
        ghost(t);
        const p = t.g.position.clone();
        burst(700, 1, 0.16, 0.12);
        tween(
            0.2,
            k => t.g.position.set(p.x, p.y, lerp(p.z, 1.05, k)),
            k => k,
        ).then(() => go(hh, 9));
    } else if (was == 'out') {
        player.out = null;
        t.state = 'pull';
        ghost(t);
        pullOut(t).then(() => go(hh, 4));
    } else {
        wakeAll();
        go(hh, 0);
    }
    ui();
});
function go(h, vz) {
    const t = h.t;
    if (vz) {
        t.state = 'held';
        free(t, [0, 0, vz]);
    } else {
        t.state = 'held';
        t.b.wakeUp();
    }
    t.b.allowSleep = false;
    if (h.up) letGo(h);
}
function letGo(h) {
    const t = h.t;
    t.b.allowSleep = true;
    if (h.zone == 'deck') {
        held = null;
        insert(t);
        return;
    }
    if (h.zone == 'slot') {
        held = null;
        home(t, h.slot);
        ui();
        return;
    }
    t.state = 'free';
    t.b.wakeUp();
    const v = t.b.velocity,
        s = v.length();
    if (s > 34) v.scale(34 / s, v);
    if (held == h) held = null;
    dropped = true;
    ui();
}
const shelfPx = () => {
    const a = v3(shelf.position.x - 2.4, shelf.position.y + 2, 0).project(cam),
        b = v3(shelf.position.x + 2.4, shelf.position.y + 2, 0).project(cam);
    return max(90, ((b.x - a.x) / 2) * innerWidth);
};
function dragMove(e) {
    const d = drag,
        dx = e.clientX - d.x,
        n = performance.now();
    if (!d.moved) {
        if (abs(dx) < 5) return;
        d.moved = true;
        undock();
        goal = null;
    }
    const dt = max(8, n - d.at);
    d.v = lerp(d.v, (-(e.clientX - d.lx) / d.px / dt) * 1000, 0.5);
    d.lx = e.clientX;
    d.at = n;
    raw = d.raw - dx / d.px;
}
function release(v) {
    const o = shelves.length < 2 ? Math.round(off) : off + (abs(v) > 0.7 ? clamp(v * 0.3, -3, 3) : 0);
    let g = Math.round(o);
    goal = g;
    ui();
    if (shelves.length < 2) say(tr('needShelf'));
}
const up = e => {
    if (drag && e.pointerId == drag.id) {
        const d = drag;
        drag = null;
        if (!d.moved) {
            if (goal == null && !docked) goal = Math.round(off);
            if (d.pl && e.type == 'pointerup' && docked) openEdit();
        } else release(performance.now() - d.at > 90 ? 0 : d.v);
        return;
    }
    if (!held || e.pointerId != held.id || held.up) return;
    held.up = true;
    if (held.t.state == 'held') letGo(held);
    else {
        const h = held;
        held = null;
        h.zone = null;
    }
};
el.addEventListener('pointerup', up);
el.addEventListener('pointercancel', up);
el.addEventListener('lostpointercapture', up);
let lx = 0,
    ly = 0;
el.addEventListener('pointermove', e => {
    point(e);
    lx = e.clientX;
    ly = e.clientY;
    if (full) return;
    if (drag) {
        if (e.pointerId == drag.id) dragMove(e);
        return;
    }
    if (e.pointerType == 'touch' && !held) hover = null;
});
let wh = null,
    whT;
el.addEventListener(
    'wheel',
    e => {
        e.preventDefault();
        const d = abs(e.deltaX) > abs(e.deltaY) ? e.deltaX : 0;
        if (!d || full || auto || moving || (drag && drag != wh) || onDock || editing) return;
        audio();
        if (!wh) {
            undock();
            goal = null;
            wh = drag = { id: -1, moved: true };
            raw = off;
        }
        raw += clamp(d, -120, 120) / 650;
        clearTimeout(whT);
        whT = setTimeout(() => {
            if (drag == wh) drag = null;
            wh = null;
            release(0);
        }, 130);
    },
    { passive: false },
);
addEventListener('pointermove', e => {
    if (full && abs(e.clientX - wx) + abs(e.clientY - wy) > 1) {
        wx = e.clientX;
        wy = e.clientY;
        wakeUi();
    }
});
let wx = 0,
    wy = 0;
el.addEventListener('dblclick', () => {
    if (auto || full) return;
    const h = pick(),
        t = h?.object.userData.t;
    if (t && t.state == 'free') home(t);
});
el.addEventListener('pointerleave', () => {
    hover = null;
    tipOff();
});
const tip = $('tip'),
    tipOff = () => tip.classList.add('off');
function hovering() {
    if (held || full || drag || auto || moving) return;
    const h = pick(),
        t = h?.object.userData.t;
    hover = t && t.state == 'shelf' ? t : null;
    const k = h?.object.userData.k,
        scr = h?.object == screen && player.tape;
    const sh = h?.object.userData.turn,
        pl = h?.object.userData.plaque;
    el.style.cursor = pl
        ? 'text'
        : choosing
          ? t
              ? 'pointer'
              : 'default'
          : (t && t.state != 'deck') || sh
            ? 'grab'
            : k || scr
              ? 'pointer'
              : 'default';
    let s = '';
    if (t) s = [t.title, t.info.date];
    else if (k) s = [tr({ ej: 'eject', play: 'play', rew: 'rewind', ffw: 'forward' }[k]), ''];
    else if (scr) s = [tr('tipPlay'), ''];
    else if (pl && docked) s = [tr('tipPlaque'), ''];
    else if (sh && docked) s = [tr('tipShelf'), ''];
    if (editing) s = '';
    if (!s) return tipOff();
    tip.textContent = s[0];
    if (s[1]) {
        const m = document.createElement('small');
        m.textContent = s[1];
        tip.append(m);
    }
    tip.classList.remove('off');
    const w = tip.offsetWidth;
    tip.style.transform = `translate(${clamp(lx - w / 2, 8, innerWidth - w - 8)}px,${max(66, ly - 52)}px)`;
}

// A damped spring pulls where the tape was grabbed. Together with gravity it hangs, swings and lags behind.
const r3 = new C.Vec3(),
    pv = new C.Vec3(),
    F = new C.Vec3(),
    Q = new T.Quaternion(),
    Q2 = new T.Quaternion(),
    ax = v3(0, 0, 0),
    DT = 1 / 240;
function pull() {
    const h = held;
    if (!h || h.t.state != 'held') return;
    const b = h.t.b,
        al = h.align;
    pv.set(h.piv.x * (1 - al), h.piv.y * (1 - al), h.piv.z * (1 - al));
    b.quaternion.vmult(pv, r3);
    b.angularVelocity.cross(r3, F);
    F.vadd(b.velocity, F);
    let gx = target.x,
        gy = target.y,
        gz = target.z;
    if (h.goal) {
        gx = lerp(gx, h.goal.x, al * 0.8);
        gy = lerp(gy, h.goal.y, al * 0.8);
        gz = lerp(gz, h.goal.z, al * 0.8);
    }
    let dx = gx - b.position.x - r3.x,
        dy = gy - b.position.y - r3.y,
        dz = gz - b.position.z - r3.z;
    const l = Math.hypot(dx, dy, dz),
        m = l > 1.1 ? 1.1 / l : 1;
    const K = 820,
        c = 34;
    F.set(dx * m * K - F.x * c, dy * m * K - F.y * c + al * 78, dz * m * K - F.z * c);
    b.applyForce(F, r3);
    const w = b.angularVelocity,
        q = b.quaternion;
    if (al > 0.02 && h.q) {
        Q.set(q.x, q.y, q.z, q.w);
        Q2.copy(h.q).multiply(Q.invert());
        if (Q2.w < 0) Q2.set(-Q2.x, -Q2.y, -Q2.z, -Q2.w);
        const a = 2 * Math.acos(min(1, Q2.w)),
            s = Math.sqrt(max(1e-8, 1 - Q2.w * Q2.w));
        ax.set(Q2.x, Q2.y, Q2.z).multiplyScalar(a / s);
        const kp = 420 * al,
            kd = 36 * al;
        w.x += (ax.x * kp - w.x * kd) * DT;
        w.y += (ax.y * kp - w.y * kd) * DT;
        w.z += (ax.z * kp - w.z * kd) * DT;
    }
    const n = 1 - al; // the front gently turns to the viewer
    F.set(0, 0, 1);
    q.vmult(F, F);
    const yaw = Math.atan2(F.x, F.z);
    w.y += (-yaw * 34 - w.y * 6) * n * DT;
    const f = 1 - 2.1 * DT;
    w.x *= f;
    w.z *= f;
}

/* ---------- Full screen ---------- */
let full = false,
    zoom = 0,
    fade = 0,
    uiT,
    moving = false,
    auto = null;
// The buttons disappear after 3 calm seconds, but only during playback
function wakeUi() {
    const f = $('full');
    f.classList.remove('rest');
    el.style.cursor = 'default';
    clearTimeout(uiT);
    if (full && player.mode == 'play')
        uiT = setTimeout(() => {
            if (full && player.mode == 'play') {
                f.classList.add('rest');
                el.style.cursor = 'none';
            }
        }, 3000);
}
$('curve').value = settings.curve;
const setCurve = () => (fullM.uniforms.curve.value = ($('curve').value / 100) * 0.2);
$('curve').oninput = () => {
    setCurve();
    wakeUi();
    settings.curve = +$('curve').value;
    saveSettings();
};
$('curve').onchange = () => $('curve').blur();
setCurve();
// 3 seconds without mouse and keyboard after a tape was inserted: zoom in, but only once per tape
let armed = null,
    idle = 0,
    ix = 0,
    iy = 0;
const stir = () => {
    idle = 0;
};
for (const n of ['pointerdown', 'pointerup', 'keydown', 'wheel']) addEventListener(n, stir, { capture: true, passive: true });
addEventListener(
    'pointermove',
    e => {
        if (abs(e.clientX - ix) + abs(e.clientY - iy) > 1) {
            ix = e.clientX;
            iy = e.clientY;
            idle = 0;
        }
    },
    true,
);
function idleStep(dt) {
    if (!armed) return;
    if (player.tape != armed) {
        if (!player.busy) armed = null;
        return;
    }
    if (
        player.mode != 'play' ||
        player.busy ||
        auto ||
        moving ||
        full ||
        held ||
        drag ||
        editing ||
        !docked ||
        !settings.auto ||
        choosing ||
        studio.isOpen ||
        !$('menu').classList.contains('off') ||
        !$('context').classList.contains('off')
    ) {
        idle = 0;
        return;
    }
    idle += dt;
    if (idle >= 3) {
        auto = { title: armed.title };
        enter(true).then(() => {
            auto = null;
            ui();
        });
    }
}
const smooth = k => k * k * k * (k * (6 * k - 15) + 10);
async function enter(slow) {
    if (full || moving || !player.tape || player.busy) return;
    armed = null;
    moving = true;
    tipOff();
    closeEdit();
    if (!slow) send('fullscreen', { on: true });
    ui();
    const p = tween(
        slow ? 7.6 : 0.9,
        k => {
            if (!auto?.skip) zoom = k;
        },
        slow ? smooth : ease,
    );
    if (auto) auto.tw = [...tweens].pop();
    await p;
    if (!player.tape || auto?.skip) {
        if (!slow) send('fullscreen', { on: false });
        const z = zoom;
        await tween(0.5, k => (zoom = z * (1 - k)));
        moving = false;
        ui();
        return;
    }
    await tween(slow ? 1.6 : 0.4, k => (fade = k));
    moving = false;
    full = true;
    if (slow) send('fullscreen', { on: true });
    el.focus({ preventScroll: true });
    ui();
    wakeUi();
}
async function leave() {
    if (!full) return;
    full = false;
    clearTimeout(uiT);
    send('fullscreen', { on: false });
    moving = true;
    ui();
    await tween(0.3, k => (fade = 1 - k));
    await tween(0.7, k => (zoom = 1 - k));
    moving = false;
    ui();
}
on('fullscreen', m => {
    document.documentElement.style.setProperty('--top', `${m.top}px`);
    if (!m.on && full) leave();
});
$('fs').onclick = () => enter();
$('fsx').onclick = leave;
// The real television: the app plays the film there, and the tape waits meanwhile
function onTV() {
    const t = player.tape;
    if (!t || player.busy || moving || auto) return;
    player.mode = 'pause';
    armed = null;
    whirr(0);
    ui();
    send('tv', { id: t.id, position: t.pos });
}
$('tv').onclick = $('ftv').onclick = onTV;
on('watched', m => {
    const t = player.tape;
    if (!t || t.id != m.id) return;
    t.pos = m.position;
    if (t.own) t.own.currentTime = t.pos;
    save();
    ui();
});
el.addEventListener('click', () => full && wakeUi());

/* ---------- Controls ---------- */
const PLAY = '<svg viewBox="0 0 20 20"><path d="M5 3v14l12-7z"/></svg>',
    PAUSE = '<svg viewBox="0 0 20 20"><path d="M4 3h4v14H4zM12 3h4v14h-4z"/></svg>';
let note = '',
    noteT,
    noteAct;
function say(s, ms = 3600, act = null) {
    note = s;
    noteAct = act;
    ui();
    clearTimeout(noteT);
    noteT = setTimeout(() => {
        note = '';
        noteAct = null;
        ui();
    }, ms);
}
function ui() {
    const p = player,
        h = $('hint'),
        show = !!p.tape && !held && !note && !auto && !choosing && copying == null,
        ns = shelves.length;
    $('count').textContent = ns < 2 ? tr('oneShelf') : tr('shelfOf', mod(Math.round(goal ?? off), ns) + 1, ns);
    $('del').disabled = ns < 2 || !!onDock;
    $('new').disabled = !!onDock;
    $('prev').disabled = $('next').disabled = ns < 2;
    $('shelves').classList.toggle('off', full || moving || !!auto);
    if (full) wakeUi();
    $('bar').classList.toggle('off', !show || full || moving);
    h.classList.toggle('off', show || full || moving);
    h.textContent =
        note ||
        (copying != null
            ? tr('copying', copying)
            : auto
              ? tr(auto.fresh ? 'adding' : 'opening', auto.title)
              : choosing
                ? tr('hintCover')
                : held
                  ? tr(held.zone == 'deck' ? 'hintDeck' : held.zone == 'slot' ? 'hintSlot' : 'hintHeld')
                  : p.busy
                    ? tr('hintBusy')
                    : p.out
                      ? tr('hintOut')
                      : !tapes.length
                        ? tr('hintEmpty')
                        : tr(picked ? 'hintInsert' : 'hintDrag'));
    h.classList.toggle('act', !!noteAct);
    if (noteAct) {
        const b = document.createElement('button');
        b.id = 'undo';
        b.textContent = tr('undo');
        b.onclick = noteAct;
        h.append(b);
    }
    $('play').innerHTML = p.mode == 'play' ? PAUSE : PLAY;
    $('play').setAttribute('aria-label', tr(p.mode == 'play' ? 'pause' : 'play'));
    $('play').title = $('fplay').title = tr('playPause');
    for (const b of ['rew', 'play', 'ffw', 'ej', 'fs', 'tv', 'ftv']) $(b).disabled = p.busy;
    $('full').classList.toggle('off', !full);
    document.querySelector('header').classList.toggle('off', full || moving || !!auto);
    $('fplay').innerHTML = p.mode == 'play' ? PAUSE : PLAY;
    $('fplay').setAttribute('aria-label', tr(p.mode == 'play' ? 'pause' : 'play'));
    $('design').setAttribute('aria-pressed', choosing);
    $('design').disabled = $('tidy').disabled = !tapes.length;
    const watching = p.mode == 'play' && !!p.tape;
    if (watching != told) {
        told = watching;
        send('playing', { on: watching });
    }
    $('snd').innerHTML = mute
        ? '<svg viewBox="0 0 20 20"><path d="M3 7h3l5-4v14l-5-4H3zM13 7.4 14.4 6 16 7.6 17.6 6 19 7.4 17.4 9 19 10.6 17.6 12 16 10.4 14.4 12 13 10.6 14.6 9z"/></svg>'
        : '<svg viewBox="0 0 20 20"><path d="M3 7h3l5-4v14l-5-4H3zM13 6.5c2 1.6 2 5.4 0 7zM15 3.6c4.200 2.600 4.200 10.200 0 12.800l-.8-1.300c3-2 3-8.200 0-10.200z"/></svg>';
    $('snd').title = tr(mute ? 'soundsOn' : 'soundsOff');
    $('snd').setAttribute('aria-label', $('snd').title);
}
for (const k of ['rew', 'play', 'ffw', 'ej'])
    $(k).onclick = () => {
        audio();
        deckAct[k]();
    };
for (const k of ['rew', 'play', 'ffw'])
    $('f' + k).onclick = () => {
        audio();
        deckAct[k]();
    };
addEventListener('click', e => {
    if (e.detail > 0) e.target.closest?.('button')?.blur();
});
let told = false;
$('snd').onclick = () => {
    mute = settings.muted = !mute;
    saveSettings();
    audio();
    if (mute) whirr(0);
    ui();
};
$('back').onclick = () => {
    saveNow();
    send('back');
};
function tidy() {
    let d = 0;
    for (const t of tapes)
        if (t.state == 'free') {
            t.state = 'anim';
            setTimeout(() => home(t), d);
            d += 90;
        }
    if (player.out && !player.busy) {
        const t = player.out;
        player.out = null;
        t.state = 'anim';
        pullOut(t)
            .then(() => home(t))
            .then(ui);
    }
    ui();
}
$('tidy').onclick = () => {
    audio();
    tidy();
};
$('prev').onclick = () => {
    audio();
    spin(-1);
};
$('next').onclick = () => {
    audio();
    spin(1);
};
$('new').onclick = () => {
    audio();
    addShelf();
};
$('del').onclick = () => {
    audio();
    removeShelf();
};
addEventListener('pagehide', saveNow);
document.addEventListener('visibilitychange', () => document.hidden && saveNow());
// Keys: space pauses, arrows jump 10 seconds (full screen) or turn the shelves, F full screen, E eject, M sound
let flash = '',
    flashT = 0;
function jump(d) {
    const t = player.tape;
    if (!t || player.busy) return;
    t.pos = max(0, t.pos + d);
    if (t.own) {
        t.pos = min(t.pos, max(0, t.own.duration - 0.2));
        t.own.currentTime = t.pos;
    }
    if (player.mode == 'rew' || player.mode == 'ffw') {
        player.mode = 'play';
        whirr(0);
        ui();
    }
    flash = (d > 0 ? '▶▶ 10 ' : '◀◀ 10 ') + tr('skip');
    flashT = 1.1;
    burst(2600, 1, 0.12, 0.08);
    tween(0.45, k => (player.noise = 0.28 * (1 - k)));
}
addEventListener('keydown', e => {
    if (e.metaKey || e.ctrlKey || e.altKey || e.target.id == 'plate' || studio.isOpen) return;
    const k = e.key.toLowerCase(),
        arrow = k == 'arrowleft' ? -1 : k == 'arrowright' ? 1 : 0;
    audio();
    if (full) wakeUi();
    if (k == 'escape') {
        if (auto) skip();
        else if (!$('menu').classList.contains('off') || !$('context').classList.contains('off')) {
            menu(false);
            context(null);
        } else if (choosing) {
            choosing = false;
            ui();
        } else if (full) leave();
        return;
    }
    if (auto || moving || (e.target.type == 'range' && arrow)) return;
    if (k == ' ') {
        if (e.target.tagName == 'BUTTON') return;
        e.preventDefault();
        if (!e.repeat) deckAct.play();
    } else if (arrow) {
        e.preventDefault();
        full ? jump(arrow * 10) : e.repeat || spin(arrow);
    } else if (e.repeat) return;
    else if (k == 'f') full ? leave() : enter();
    else if (k == 'e') deckAct.ej();
    else if (k == 'm') $('snd').click();
    else return;
    e.preventDefault();
});

/* ---------- Opening a video from outside: turn the shelf, show the tape, insert it, zoom in ---------- */
const waits = new Set(),
    until = c => new Promise(r => waits.add({ c, r })),
    pause = d => tween(d, () => {});
function skip() {
    if (!auto) return;
    auto.skip = true;
    if (auto.tw) auto.tw.t = auto.tw.d;
}
async function showShelf(id) {
    await until(() => docked && !onDock);
    const n = shelves.length,
        i = shelves.findIndex(x => x.id == id);
    let d = i - mod(Math.round(off), n);
    if (d > n / 2) d -= n;
    if (d < -n / 2) d += n;
    if (!d) return;
    undock();
    goal = Math.round(off) + d;
    ui();
    await until(() => docked);
    await pause(0.25);
}
async function openTape(t, fresh) {
    if (auto || held || drag || moving || full) return;
    auto = { title: t.title, fresh };
    picked = true;
    closeEdit();
    tipOff();
    note = '';
    ui();
    await until(() => !player.busy && t.state != 'anim' && t.state != 'pull');
    if (player.tape == t) {
        if (player.mode != 'play') {
            player.mode = 'play';
            whirr(0);
        }
    } else {
        let from;
        const g = t.g;
        if (t.state == 'out') {
            player.out = null;
            t.state = 'anim';
            await pullOut(t);
        } else if (t.state == 'shelf') {
            await showShelf(t.shelf);
            await pause(fresh ? 0.35 : 0.1);
            t.state = 'anim';
            ghost(t);
            burst(700, 1, 0.16, 0.12);
            const p = g.position.clone();
            await tween(0.4, k => g.position.set(p.x, p.y, lerp(p.z, 1.2, k)));
        }
        t.state = 'anim';
        ghost(t);
        from = g.position.clone();
        const q = g.quaternion.clone(),
            to = v3(tall ? 0 : -0.1, tall ? 3.4 : 2.75, tall ? 4 : 4.4),
            arc = v3(0, 0.35, 0.4),
            e = new T.Euler(),
            q2 = new T.Quaternion();
        await tween(1, k => {
            g.position.lerpVectors(from, to, k).addScaledVector(arc, 4 * k * (1 - k));
            e.set(0.03, -0.12, 0.16 * sin(k * PI * 1.5) * (1 - k * 0.6));
            g.quaternion.slerpQuaternions(q, q2.setFromEuler(e), min(1, k * 1.15));
        });
        const z0 = g.quaternion.clone();
        await tween(
            0.75,
            k => {
                e.set(0.03, -0.12 + 0.2 * k, -0.096 * Math.exp(-4 * k) * cos(k * 9));
                g.quaternion.slerpQuaternions(z0, q2.setFromEuler(e), min(1, k * 6));
            },
            k => k,
        );
        await insert(t);
    }
    save();
    if (!settings.auto) auto.skip = true;
    if (!auto.skip) await pause(1.3);
    if (!auto.skip && player.tape == t) {
        ui();
        await enter(true);
    }
    armed = null;
    auto = null;
    ui();
    if (full) wakeUi();
}
async function addAndOpen(t) {
    auto = { title: t.title, fresh: true };
    ui();
    await showShelf(t.shelf);
    t.g.visible = true;
    const e = slotPos(t.slot);
    t.state = 'anim';
    ghost(t);
    t.g.position.set(e.x + 1.2, e.y + 5, 3);
    t.g.quaternion.copy(qShelf);
    t.g.rotateZ(0.4);
    await home(t);
    auto = null;
    await openTape(t, true);
}
const ready = () => !(auto || held || drag || moving || full || player.busy || studio.isOpen || !docked || onDock);

/* ---------- Recordings that come and go ---------- */
let copying = null,
    choosing = false;
function drop(t) {
    const e = [t.shelf, t.slot, Math.round(t.pos)];
    t.gone = true;
    if (player.tape == t) {
        if (full) leave();
        closeFilm(t);
        player.tape = null;
        player.mode = 'stop';
        player.on = 0;
        standB.position.y = -20;
        standB.aabbNeedsUpdate = true;
        whirr(0);
    }
    if (player.out == t) player.out = null;
    if (held?.t == t) held = null;
    if (hover == t) hover = null;
    if (armed == t) armed = null;
    gone[t.id] = e;
    if (t.b.world) world.removeBody(t.b);
    scene.remove(t.g, t.sleeve);
    t.cover?.dispose();
    t.mat.dispose();
    tapes.splice(tapes.indexOf(t), 1);
}
/** Compares the shelves with the recordings. Tapes that are being moved right now stay until the next time. */
function sync(list) {
    const known = new Map(tapes.map(t => [t.id, t])),
        now = new Set(list.map(i => i.id));
    let changed = false;
    for (const t of [...tapes])
        if (!now.has(t.id) && !['anim', 'pull', 'held'].includes(t.state)) {
            drop(t);
            changed = true;
        }
    for (const info of list) {
        const t = known.get(info.id);
        if (t) {
            if (JSON.stringify(info) != JSON.stringify(t.info)) {
                const design = info.version != t.info.version;
                t.info = info;
                if (design) t.design = undefined;
                t.ready = false;
                t.cover ? later.add(t) : undress(t);
                changed = true;
            }
            continue;
        }
        const n = mk(info, tapes.length),
            e = gone[info.id];
        delete gone[info.id];
        tapes.push(n);
        n.shelf = -1;
        if (e?.[2] >= 0) n.pos = e[2];
        if (e && shelves.some(x => x.id == e[0]) && !owner(e[0], e[1])) {
            n.shelf = e[0];
            n.slot = e[1];
        } else place(n, cur());
        ghost(n);
        changed = true;
    }
    if (changed) {
        placeFaces();
        for (const t of tapes) if (t.state == 'shelf' && inFront(t)) fix(t);
        listTapes();
        ui();
        save();
    }
}
on('tapes', m => sync(m.tapes));
on('copying', m => {
    copying = m.progress;
    ui();
});
on('drag', m => {
    if (!studio.isOpen) m.on ? say(tr('drop'), 60000) : say('', 0);
});
let requests = 0;
on('open', async m => {
    const request = ++requests;
    sync(m.tapes);
    const t = tapes.find(t => t.id == m.id);
    if (!t) return;
    if (full) leave();
    if (choosing) {
        choosing = false;
        ui();
    }
    menu(false);
    context(null);
    await until(ready);
    // If several videos were waiting, only the last one plays.
    if (t.gone || request != requests) return;
    m.fresh && t.state == 'shelf' ? addAndOpen(t) : openTape(t);
});
// Keeps the video element in step with the buttons of the VCR
function ownStep(t, dt) {
    const v = t.own,
        p = player;
    v.muted = mute || !!v.quiet;
    if (p.mode == 'play') {
        // Playing on at the end would start the film again, and WebKit may report the end a moment late.
        if (v.ended || (v.paused && v.currentTime > v.duration - 0.05)) {
            if (t.pos > 0 && !t.over) {
                t.over = true;
                p.mode = 'pause';
                t.pos = v.duration;
                save();
                ui();
                return;
            }
        } else t.over = false;
        if (v.paused && !v.wait) {
            v.wait = true;
            v.play()
                .catch(() => {
                    v.quiet = true;
                })
                .finally(() => (v.wait = false));
        }
        t.pos = v.currentTime;
    } else {
        if (!v.paused && !v.wait) v.pause();
        const r = { rew: -14, ffw: 14 }[p.mode];
        if (r) {
            t.pos = clamp(t.pos + r * dt, 0, v.duration || 0);
            if (!v.seeking) v.currentTime = t.pos;
            if (t.pos <= 0 || t.pos >= v.duration - 0.1) {
                p.mode = t.pos <= 0 ? 'play' : 'pause';
                whirr(0);
                clack();
                ui();
            }
        }
    }
}
const menu = on => {
    $('menu').classList.toggle('off', !on);
    $('open').setAttribute('aria-expanded', on);
};
$('open').onclick = () => {
    audio();
    context(null);
    menu($('menu').classList.contains('off'));
};
$('choose').onclick = () => {
    menu(false);
    send('choose');
};
// Switch: zoom in after a tape was inserted, or stay with the small television
const showZoom = () => $('azoom').setAttribute('aria-checked', settings.auto);
showZoom();
$('azoom').onclick = () => {
    settings.auto = !settings.auto;
    showZoom();
    saveSettings();
};
// Menu of a single tape
let chosen = null;
function context(t, x, y) {
    chosen = t;
    const c = $('context');
    c.classList.toggle('off', !t);
    if (!t) return;
    $('cinsert').disabled = t.state == 'deck' || player.busy;
    $('chome').classList.toggle('gone', !['free', 'out'].includes(t.state));
    tipOff();
    c.style.left = clamp(x, 8, innerWidth - c.offsetWidth - 8) + 'px';
    c.style.top = clamp(y, 8, innerHeight - c.offsetHeight - 8) + 'px';
    $('cinsert').focus({ preventScroll: true });
}
addEventListener('contextmenu', e => {
    if (e.target.matches('input,textarea')) return;
    e.preventDefault();
    if (e.target != el || full || auto || moving || held || drag || editing) return;
    menu(false);
    point(e);
    const t = pick()?.object.userData.t;
    context(
        t && ['shelf', 'free', 'out', 'deck'].includes(t.state) && !(player.busy && t.state == 'out') ? t : null,
        e.clientX,
        e.clientY,
    );
});
const withChosen = f => () => {
    const t = chosen;
    context(null);
    audio();
    if (t && !t.gone) f(t);
};
$('cinsert').onclick = withChosen(t => putIn(t));
$('cdesign').onclick = withChosen(t => design(t));
$('cedit').onclick = withChosen(t => {
    saveNow();
    send('edit', { id: t.id });
});
$('chome').onclick = withChosen(async t => {
    if (t.state == 'out') {
        player.out = null;
        t.state = 'anim';
        await pullOut(t);
        home(t);
        ui();
    } else if (t.state == 'free') home(t);
});
$('design').onclick = () => {
    menu(false);
    context(null);
    choosing = !choosing;
    ui();
};
async function design(t) {
    menu(false);
    context(null);
    tipOff();
    ui();
    // The room stands still meanwhile, so the film has to stop right away.
    if (player.tape && !player.busy) {
        player.mode = 'pause';
        player.tape.own?.pause();
        whirr(0);
    }
    ui();
    if (t.info.hasDesign && t.design === undefined)
        t.design = await fetch(address('design', t.id, '?v=' + t.info.version))
            .then(r => (r.ok ? r.json() : null))
            .catch(() => null);
    send('designing', { on: true });
    const result = await studio.open(t.info, t.design);
    send('designing', { on: false });
    el.focus({ preventScroll: true });
    if (result === undefined || t.gone) return;
    t.design = result;
    t.info.hasDesign = !!result;
    send('design', { id: t.id, design: result && JSON.stringify(result) });
    decorate(t);
}
addEventListener(
    'pointerdown',
    e => {
        if (!e.target.closest('#menu,#open')) menu(false);
        if (!e.target.closest('#context')) context(null);
    },
    true,
);
function putIn(t) {
    if (!['shelf', 'free', 'out'].includes(t.state) || player.busy || held || !docked || auto) return;
    picked = true;
    if (t.state == 'out') {
        player.out = null;
        t.state = 'anim';
        pullOut(t).then(() => insert(t));
        return;
    }
    if (t.state == 'shelf' && !inFront(t)) {
        t.g.visible = true;
        t.g.position.set(shelf.position.x, shelf.position.y + 7, 2);
        t.g.quaternion.copy(qShelf);
    }
    insert(t);
}
// The same tapes as buttons, for keyboard and VoiceOver
function listTapes() {
    $('list').replaceChildren(
        ...tapes.map(t => {
            const b = document.createElement('button');
            b.textContent = tr('insertTape', [t.title, t.info.date].filter(Boolean).join(', '));
            b.onclick = () => {
                audio();
                putIn(t);
            };
            return b;
        }),
    );
}

/* ---------- Picture on the tube ---------- */
const one = canvas(1, 1).getContext('2d', { willReadFrequently: true });
let osd = 0,
    frame = 0;
let shown = '',
    shownAt = 0;
function picture() {
    const p = player,
        t = p.tape,
        g = vg;
    if (!p.power) return;
    const v = t?.own,
        film = !p.blue && v;
    // Not every window is told about new pictures of the film, for example one that is covered.
    if (film && p.mode == 'play' && secs - shownAt > 0.12) filmPicture++;
    const mark = film
            ? flashT > 0
                ? flash
                : { play: osd < 4 ? 'PLAY ▶' : '', pause: 'PAUSE', rew: '◀◀', ffw: '▶▶' }[p.mode] || ''
            : '',
        clock = film && (osd < 4 || p.mode != 'play' || flashT > 0) ? fmt(t.pos) : '',
        now = [film ? filmPicture : '', !!film, !!t, mark, clock].join();
    if (now == shown) return;
    shown = now;
    shownAt = secs;
    g.setTransform(1, 0, 0, 1, 0, 0);
    if (film) {
        rect(g, 0, 0, 768, 576, '#000');
        const k = min(768 / v.videoWidth, 576 / v.videoHeight),
            w = v.videoWidth * k,
            h = v.videoHeight * k;
        if (v.readyState > 1) g.drawImage(v, (768 - w) / 2, (576 - h) / 2, w, h);
        else shown = '';
    } else rect(g, 0, 0, 768, 576, '#1430c8');
    g.scale(1.6, 1.6);
    g.font = '34px VT323,monospace';
    g.textAlign = 'left';
    const w = (x, q, y) => {
        g.fillStyle = '#0008';
        g.fillText(q, x + 2, y + 2, 450 - x);
        g.fillStyle = '#fff';
        g.fillText(q, x, y, 450 - x);
    };
    if (film) {
        w(34, mark, 58);
        w(340, clock, 58);
    } else w(34, t ? 'VIDEO 1' : tr('noTape'), 58);
    vidT.needsUpdate = true;
    // Reading a picture back makes the graphics chip wait, so this happens only a few times per second.
    if (!film || secs - glowAt > 0.16) {
        glowAt = secs;
        one.drawImage(vid, 0, 0, 1, 1);
        const d = one.getImageData(0, 0, 1, 1).data;
        glowTo.setRGB(d[0] / 255, d[1] / 255, d[2] / 255, T.SRGBColorSpace);
        if (!film) glow.color.copy(glowTo);
    }
}
let glowAt = 0;
const glowTo = new T.Color();
let dispS = '';
function display(now) {
    const p = player,
        b = now % 1 < 0.5,
        s = p.tape ? fmt(p.tape.pos) : p.busy ? 'LOAD' : b ? '12:00' : '';
    const k = s + p.mode;
    if (k == dispS) return;
    dispS = k;
    const g = dispC.getContext('2d');
    rect(g, 0, 0, 384, 112, '#071013');
    g.fillStyle = '#6ff2dc';
    g.textBaseline = 'middle';
    g.textAlign = 'right';
    g.font = '96px VT323,monospace';
    g.fillText(s, 364, 56);
    if (p.tape) {
        g.textAlign = 'left';
        if (p.mode == 'pause') {
            rect(g, 22, 38, 12, 38, '#6ff2dc');
            rect(g, 42, 38, 12, 38, '#6ff2dc');
        } else
            poly(
                g,
                '#6ff2dc',
                ...(p.mode == 'rew'
                    ? [
                          [54, 36],
                          [54, 78],
                          [20, 57],
                      ]
                    : [
                          [20, 36],
                          [20, 78],
                          [54, 57],
                      ]),
            );
    }
    dispT.needsUpdate = true;
}

/* ---------- Loop ---------- */
let last = performance.now(),
    acc = 0,
    secs = 0;
const tmp = v3(0, 0, 0),
    look = v3(0, 0, 0);
function step(dt) {
    for (const w of [...tweens]) {
        w.t += dt;
        const k = min(1, w.t / w.d);
        w.fn(w.e(k));
        if (k >= 1) {
            tweens.delete(w);
            w.r();
        }
    }
    turnStep(dt);
    if (!docked) placeFaces();
    bump *= Math.exp(-dt * 9);
    const h = held;
    if (h && h.t.state == 'held') {
        ray.setFromCamera(mp, cam);
        aim();
        const s = nearSlot();
        if (h.from != null && !h.away) {
            const p = slotPos(h.from),
                a = atZ(0);
            if (abs(a.x - p.x) > 0.8 || abs(a.y - p.y) > 1.3) h.away = true;
        }
        const slow = target.distanceTo(h.lastT || target) < 6 * dt;
        h.lastT = target.clone();
        h.dwell = s != null && h.away && (slow || h.zone == 'slot') ? h.dwell + dt : 0;
        const z = overDeck() && !player.busy ? 'deck' : h.dwell > 0.55 ? 'slot' : null;
        if (z == 'deck') {
            h.goal = slotWorld(1.15);
            h.goal.y += 1.15 * clamp(h.t.g.quaternion.angleTo(qDeck) * 1.6 - 0.25, 0, 1);
            h.q = qDeck;
        }
        if (z == 'slot') {
            h.slot = s;
            h.goal = slotPos(s).setZ(1.1);
            h.q = qShelf;
        }
        if (z != h.zone) {
            h.zone = z;
            ui();
        }
        h.align = lerp(h.align, z ? 1 : 0, 1 - Math.exp(-dt * (z ? 11 : 16)));
        el.style.cursor = 'grabbing';
    }
    acc += dt;
    while (acc >= DT) {
        pull();
        world.step(DT);
        acc -= DT;
    }
    for (const t of tapes) {
        if (t.state == 'free' || t.state == 'held') {
            const p = t.b.position;
            if (
                t.state == 'free' &&
                (p.y < -0.8 ||
                    p.z < -1.7 ||
                    !isFinite(p.x) ||
                    frus.planes[0].distanceToPoint(p) < -0.6 ||
                    frus.planes[1].distanceToPoint(p) < -0.6 ||
                    p.z > wf.position.z + 0.6)
            ) {
                home(t);
                continue;
            }
            t.g.position.copy(p);
            t.g.quaternion.copy(t.b.quaternion);
        } else if (t.state == 'shelf') {
            t.lift = lerp(t.lift, hover == t ? 1 : 0, 1 - Math.exp(-dt * 16));
            if (docked && t.lift > 0.001) t.g.position.z = -0.68 + t.lift * 0.24;
        }
    }
    const gl = h?.zone == 'deck' ? 1 : h ? 0.35 : 0;
    slotGlow.material.opacity = lerp(slotGlow.material.opacity, gl * (0.75 + 0.25 * sin(secs * 6)), 0.15);
    const m = slotMark.material;
    m.opacity = lerp(m.opacity, h?.zone == 'slot' ? 0.4 : 0, 0.2);
    if (h?.zone == 'slot') slotMark.position.copy(slotPos(h.slot)).setZ(-0.12);
    flashT -= dt;
    idleStep(dt);
    for (const w of [...waits])
        if (w.c()) {
            waits.delete(w);
            w.r();
        }
    const p = player,
        t = p.tape;
    p.power = clamp(p.power + (p.on ? dt * 1.7 : -dt * 3), 0, 1);
    if (t?.own && p.mode != 'stop' && !p.busy) {
        ownStep(t, dt);
        osd = p.mode == 'play' ? osd + dt : 0;
        // Quitting in the middle of a film must not lose the position.
        if ((sinceSave += dt) > 10) {
            sinceSave = 0;
            save();
        }
    } else osd = 0;
    coverStep();
}
// Everything that throws a shadow, as a number that changes with every movement.
function shadowState() {
    let h = 0;
    const add = v => (h = (Math.imul(h, 31) + v) | 0);
    scene.traverseVisible(o => {
        if (!o.castShadow) return;
        add(o.id);
        const m = o.matrixWorld.elements;
        for (let i = 0; i < 15; i++) add((m[i] * 8192) | 0);
    });
    return h;
}
let shadowsAt = null;
function drawRoom() {
    // The back of the shelf cannot be seen while the shelf stands still. Its tapes are half of the work.
    const back = docked ? tapes.filter(t => t.state == 'shelf' && t.g.visible && !inFront(t)) : [];
    for (const t of back) t.g.visible = false;
    // Instead of them, the panel keeps the light out of the niche.
    for (const f of faces) f.userData.rear.castShadow = docked && f.userData.id != cur().id;
    scene.updateMatrixWorld();
    const now = shadowState();
    if (now != shadowsAt) {
        shadowsAt = now;
        ren.shadowMap.needsUpdate = true;
    }
    ren.render(scene, cam);
    for (const t of back) t.g.visible = true;
}
let timeText = '';
function draw() {
    const p = player,
        sp = { rew: 0.42, ffw: 0.42, pause: 0.16 }[p.mode] || 0;
    picture();
    display(secs);
    if (p.tape) {
        const text = fmt(p.tape.pos);
        if (text != timeText) $('time').textContent = $('ftime').textContent = timeText = text;
    }
    for (const m of [scrM, fullM]) {
        m.uniforms.time.value = secs % 100;
        m.uniforms.power.value = p.power;
        m.uniforms.noise.value = max(sp, p.tape || p.blue ? p.noise : 0);
    }
    glow.color.lerp(glowTo, 0.35);
    glow.intensity = p.power * (13 + 1.2 * sin(secs * 23) * sin(secs * 7));
    fullM.uniforms.fade.value = fade;
    if (fade >= 1) {
        ren.render(fsScene, fsCam);
        return;
    }
    const sx = deck.position.x + scx,
        sy = VH + scy,
        tn = Math.tan((cam.fov * PI) / 360),
        dz = max(SHI / 2 / tn, SWI / 2 / tn / cam.aspect) * 1.045 + 1.1;
    tmp.copy(base.p);
    look.copy(base.t);
    tmp.lerp(v3(sx, sy, dz), zoom);
    look.lerp(v3(sx, sy, 0), zoom);
    tmp.y += bump * 0.022 * sin(secs * 70);
    cam.position.copy(tmp);
    cam.lookAt(look);
    cam.updateProjectionMatrix();
    drawRoom();
    if (fade > 0) {
        ren.autoClear = false;
        ren.render(fsScene, fsCam);
        ren.autoClear = true;
    }
    placeEdit();
}
// What is drawn how often: movements with every frame of the screen, a film with every picture it has,
// and a room that stands still a few times per second. That saves the battery and helps slower Macs.
let calmT = 0,
    sinceSave = 0,
    filmPicture = 0,
    drawnPicture = 0,
    drawnAt = 0;
const moves = () =>
    held ||
    drag ||
    !docked ||
    moving ||
    auto ||
    tweens.size ||
    bump > 0.001 ||
    player.power != (player.on ? 1 : 0) ||
    tapes.some(t => (t.state == 'free' && t.b.sleepState != 2) || abs(t.lift - (hover == t ? 1 : 0)) > 0.002);
const shows = () =>
    (player.on && player.mode != 'pause') || player.noise > 0.01 || full || wanted.size || later.size || loading;
function due(dt) {
    if (moves()) {
        calmT = 0;
        return true;
    }
    if (shows()) {
        calmT = 0;
        // The noise of the tube needs its 30 pictures per second even if the film has fewer.
        return filmPicture != drawnPicture || secs - drawnAt > 0.03;
    }
    calmT += dt;
    return calmT <= 0.6 || frame % 15 == 0;
}
for (const n of ['pointermove', 'pointerdown', 'keydown', 'wheel', 'resize'])
    addEventListener(n, () => (calmT = 0), { capture: true, passive: true });
// A Mac that cannot keep up while something moves gets fewer pixels, and at last simpler shadows.
const LEVELS = [
    { pixels: 1, shadow: 4096 },
    { pixels: 0.75, shadow: 4096 },
    { pixels: 0.6, shadow: 2048 },
];
let level = 0,
    judged = !!window.steadyQuality,
    paced = false,
    gaps = [],
    firstPace = 0;
function setLevel(n) {
    const old = LEVELS[level].shadow,
        { shadow } = LEVELS[n];
    level = n;
    document.documentElement.classList.toggle('light', n == 2);
    if (old != shadow) {
        key.shadow.mapSize.set(shadow, shadow);
        key.shadow.radius = (2.6 * shadow) / 4096;
        key.shadow.map?.dispose();
        key.shadow.map = null;
        shadowsAt = null;
    }
    layout();
}
function pace(gap) {
    // Longer gaps come from other work, such as a window that was covered.
    if (judged || gap > 200) return;
    gaps.push(gap);
    if (gaps.length < 45) return;
    const middle = gaps.sort((a, b) => a - b)[22];
    gaps = [];
    if (!level) firstPace = middle;
    if (middle < 22) return;
    if (level < 2) return setLevel(level + 1);
    // If it did not help, the screen itself is slower, for example in low power mode.
    if (middle > firstPace * 0.9) setLevel(0);
    judged = true;
}
function tick(now) {
    requestAnimationFrame(tick);
    const gap = now - last,
        dt = min(0.05, gap / 1000);
    last = now;
    if (studio.isOpen) return;
    secs += dt;
    frame++;
    step(dt);
    if (frame % 3 == 0 && calmT < 0.6) hovering();
    if (!due(dt)) {
        paced = false;
        return;
    }
    if (paced) pace(gap);
    paced = !!moves() && !wanted.size && !later.size && !loading;
    drawnAt = secs;
    draw();
    drawnPicture = filmPicture;
}

start();
layout();
dock();
listTapes();
addEventListener('resize', layout);
ui();
// The first covers are there before the room appears.
for (let i = 0; i < 60 && wanted.size; i++) coverStep();
const patience = performance.now() + 2500;
while ((later.size || loading) && performance.now() < patience) {
    coverStep();
    await new Promise(r => setTimeout(r, 15));
}
draw();
window.library = {
    get state() {
        return {
            frame,
            visible: document.visibilityState,
            zoom,
            fade,
            full,
            auto: !!auto,
            docked,
            off,
            mode: player.mode,
            busy: player.busy,
            pos: player.tape?.pos,
            playing: player.tape?.id,
            shelves: shelves.length,
            tapes: tapes.length,
            level,
            covers: tapes.filter(t => t.ready).length,
            note,
            curve: fullM.uniforms.curve.value,
            time: player.tape?.own?.currentTime,
        };
    },
    parts: {
        tapes,
        shelves: () => shelves,
        player,
        cam,
        T,
        deck,
        screen,
        shelf,
        frus,
        wf,
        slotWorld,
        slotPos,
        step,
        draw,
        pace,
        state,
        inFront,
        get held() {
            return held;
        },
        vg,
        ren,
        settings,
        world,
        design,
    },
};
$('load').style.opacity = 0;
setTimeout(() => $('load').remove(), 500);
send('shown');
requestAnimationFrame(t => {
    last = t;
    tick(t);
});
