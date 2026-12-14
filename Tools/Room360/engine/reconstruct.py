"""Offline RGB-D registration for Studio. Private working set, one new PLY per run."""

import sys, tempfile, struct, plistlib, ctypes, shutil
from pathlib import Path
import numpy as np, cv2 as cv
from scipy.spatial.transform import Rotation as Rot, Slerp
from scipy.sparse import coo_matrix, diags, csr_matrix
from scipy.sparse.csgraph import connected_components
from scipy.sparse.linalg import spsolve
from scipy.spatial import cKDTree
from concurrent.futures import ThreadPoolExecutor

source, target = map(Path, sys.argv[1:])
temp = tempfile.TemporaryDirectory()
D = temp.name + "/"


def require(ok, msg):
    if not ok:
        raise ValueError(msg)


require(not target.exists(), "Elige otro nombre para la nube.")
print("Leyendo RGB, LiDAR y movimiento…")
idx = []
lib = ctypes.CDLL("/usr/lib/libcompression.dylib")
with (source / "frames.bin").open("rb") as f, open(D + "cam.h264", "wb") as o, open(
    D + "z", "wb"
) as depth:
    while h := f.read(12):
        n, t = struct.unpack(">Id", h)
        require(
            0 < n <= 16777216 and len(idx) < 10000, "Toma demasiado grande o dañada."
        )
        d = plistlib.loads(f.read(n))
        require(
            (d["dw"], d["dh"]) == (320, 180)
            and d["width"] * 9 == d["height"] * 16
            and d.get("motion")
            and len(d["motion"]) >= 11
            and d.get("depth")
            and d.get("intrinsics")
            and abs(d["time"] - d["depthTime"]) < 0.035,
            "Se requiere RGB 16:9, LiDAR 320×180 sincronizado y movimiento.",
        )
        idx.append([None, None, t, None, d["motion"], d["intrinsics"]])
        buf = ctypes.create_string_buffer(230400)
        b = d["depth"]
        require(
            lib.compression_decode_buffer(buf, len(buf), b, len(b), None, 0x801)
            == len(buf),
            "Profundidad incompatible.",
        )
        depth.write(buf)
        b = d["rgb"]
        o.write(b"\0\0\0\1" + d["sps"] + b"\0\0\0\1" + d["pps"])
        while b:
            k = int.from_bytes(b[:4], "big")
            require(0 < k <= len(b) - 4, "RGB incompleto.")
            o.write(b"\0\0\0\1" + b[4 : 4 + k])
            b = b[4 + k :]
N = len(idx)
require(N >= 12, "Se necesitan al menos 12 pares RGB-D.")
require(
    shutil.disk_usage(D).free > N * 691200 + 2_000_000_000,
    "Espacio temporal insuficiente.",
)
print(f"Decodificando {N} pares…")
cap = cv.VideoCapture(D + "cam.h264", cv.CAP_FFMPEG)
im = np.memmap(D + "images", np.uint8, "w+", shape=(N, 360, 640, 3))
for i in range(N):
    ok, x = cap.read()
    require(ok, f"RGB incompleto en el cuadro {i}.")
    im[i] = cv.resize(x, (640, 360), interpolation=cv.INTER_AREA)
cap.release()
m = np.array([x[4] for x in idx])
Ks = np.array([x[5] for x in idx]) * [640, 360, 640, 360]
Ks[:, 2:] -= 0.5
z = np.memmap(D + "z", np.float32, "r", shape=(N, 180, 320))
B = np.array([[0, -1, 0], [-1, 0, 0], [0, 0, -1]])
M = Rot.from_quat(m[:, 6:10]).as_matrix() @ B


def back(i, uv):
    k = Ks[i]
    v = uv.astype(int)
    h = z[i, v[:, 1] // 2, v[:, 0] // 2]
    return np.column_stack([(uv - k[2:]) / k[:2], np.ones(len(uv))]) * h[:, None]


cv.setNumThreads(1)
# Skip long holds. Near-identical views overweight any moving foreground.
index = np.arange(N)
delta = np.linalg.norm(
    M[np.minimum(index + 12, N - 1), :, 2] - M[np.maximum(index - 12, 0), :, 2], axis=1
)
candidates = index[delta > 0.032]
if len(candidates) < max(12, N // 5):
    candidates = index
ids = candidates[:: max(1, int(np.ceil(len(candidates) / 420)))]
print(f"Comparando {len(ids)} perspectivas…")
print("Buscando coincidencias entre vistas…")


def feat(i):
    gray = cv.cvtColor(im[i], cv.COLOR_BGR2GRAY)
    kp, de = cv.SIFT_create(600, contrastThreshold=0.019).detectAndCompute(gray, None)
    if de is None:
        return (np.empty((0, 3)), None)
    uv = np.array([k.pt for k in kp])
    p = back(i, uv)
    ok = (p[:, 2] > 0.14) & (p[:, 2] < 5)
    return p[ok], np.sqrt(de[ok] / (de[ok].sum(axis=1)[:, None] + 1e-6))


with ThreadPoolExecutor(4) as e:
    feats = list(e.map(feat, ids))


def pairs(i):
    n = ids[i]
    p, ds = feats[i]
    res = []
    if len(p) < 8:
        return res
    tree = cv.FlannBasedMatcher(dict(algorithm=1, trees=3), dict(checks=28))
    tree.add([ds])
    tree.train()
    for j in range(i):
        k = ids[j]
        if i - j > 3 and (
            M[n, :, 2] @ M[k, :, 2] < 0.54
            or (i - j < 10 and (i - j) % 3)
            or (i - j >= 10 and (j + i) % 4)
        ):
            continue
        q, dd = feats[j]
        if len(q) < 8:
            continue
        matches = [
            (a.trainIdx, a.queryIdx)
            for a, b in tree.knnMatch(dd, k=2)
            if a.distance < 0.76 * b.distance
        ]
        if len(matches) < 6:
            continue
        matches = np.unique(np.array(matches), axis=0)
        a, b = matches.T
        diff = p[a] @ M[n].T - q[b] @ M[k].T
        # broad consensus using orientation prior

        t = cKDTree(diff)
        v = t.query_ball_point(diff, 0.112, return_length=True)
        if max(v) < 6:
            continue
        ok = np.linalg.norm(diff - diff[v.argmax()], axis=1) < 0.15
        res.append((i, j, p[a[ok]], q[b[ok]]))
    return res


with ThreadPoolExecutor(4) as e:
    edges = sum(e.map(pairs, range(len(ids))), [])

E = [e for e in edges if len(e[2]) >= 7]
require(E, "Sin vistas coincidentes.")
L = len(ids)


def graph(E):
    a, b = zip(*[(i, j) for i, j, *_ in E])
    n, c = connected_components(
        coo_matrix((np.ones(len(a)), (a, b)), shape=(L, L)), directed=False
    )
    return sorted([np.where(c == j)[0] for j in range(n)], key=len, reverse=True)


def rotations(delay):
    ti, ii = np.unique(m[:, 10], return_index=True)
    return Slerp(ti, Rot.from_matrix(M[ii]))(
        np.clip(
            np.array(idx, dtype=object)[ids, 2].astype(float) + delay, ti[0], ti[-1]
        )
    ).as_matrix()


component = graph(E)[0]
require(len(component) >= max(6, len(ids) // 5), "Poco solapamiento entre vistas.")
remap = {old: new for new, old in enumerate(component)}
E = [(remap[i], remap[j], p, q) for i, j, p, q in E if i in remap and j in remap]
ids = ids[component]
L = len(ids)
print(f"Alineando {L} vistas…")
r0 = rotations(-0.008)
r = r0.copy()
a, b = map(np.array, zip(*[(i, j) for i, j, p, q in E]))
p, q = map(np.vstack, zip(*[(p, q) for _, _, p, q in E]))
k = np.repeat(np.arange(len(E)), [len(x[2]) for x in E])
I = a[k]
J = b[k]


def incidence(i, j):
    u = np.arange(len(i))
    return coo_matrix(
        (np.r_[np.ones(len(i)), -np.ones(len(i))], (np.r_[u, u], np.r_[i, j])),
        shape=(len(i), L),
    ).tocsr()


B = incidence(a, b)


def apply(R, x):
    return np.einsum("ijk,ik->ij", R, x)


diff = np.array([np.median(q @ r[j].T - p @ r[i].T, axis=0) for i, j, p, q in E])
pos = np.zeros((L, 3))
# Robust translation graph, then joint SE(3) refinement with IMU prior.
for it in range(9):
    w = np.minimum(np.bincount(k), 65) / (
        1 + (np.linalg.norm(B @ pos - diff, axis=1) / (0.04 if it else 10)) ** 2
    )
    W = B.T @ diags(w)
    pos = spsolve(W @ B + diags([1e-7] * L), W @ diff)


def jac(x):
    a, b, c = x.T
    o = np.zeros_like(a)
    h = o + 1
    return np.stack(
        [h, o, o, o, c, -b, o, h, o, -c, o, a, o, o, h, b, -a, o], 1
    ).reshape(-1, 3, 6)


def mat(ii, jj, x, y):
    col = np.arange(6)
    row = np.arange(len(ii) * 3)[:, None]
    return coo_matrix(
        (
            np.concatenate([jac(x), -jac(y)], 2).ravel(),
            (
                np.broadcast_to(row, (len(ii) * 3, 12)).ravel(),
                np.repeat(
                    np.column_stack([ii[:, None] * 6 + col, jj[:, None] * 6 + col]),
                    3,
                    axis=0,
                ).ravel(),
            ),
        ),
        shape=(len(ii) * 3, L * 6),
    ).tocsr()


for it in range(8):
    x = apply(r[I], p)
    y = apply(r[J], q)
    err = x + pos[I] - y - pos[J]
    norm = np.linalg.norm(err, axis=1)
    w = 1 / (1 + (norm / max(0.014, 0.045 - 0.008 * it)) ** 2)
    A = mat(I, J, x, y)
    W = A.T.multiply(np.repeat(w, 3)).tocsr()
    prior = np.tile([0.00001] * 3 + [1.5, 1.5, 0.18], L)
    d = spsolve(
        W @ A + diags(prior),
        -W @ err.ravel()
        - prior
        * np.column_stack(
            [pos, Rot.from_matrix(r @ r0.transpose(0, 2, 1)).as_rotvec()]
        ).ravel(),
    ).reshape(-1, 6)
    r = Rot.from_rotvec(d[:, 3:]).as_matrix() @ r
    pos += d[:, :3]

good = norm < 0.045
support = np.bincount(np.r_[I[good], J[good]], minlength=L)
bad = support < 15
err = norm
print("Afinando las superficies LiDAR…")
ok = (err < 0.045) & ~bad[I] & ~bad[J]
I, J, p, q = [x[ok] for x in [I, J, p, q]]
r0 = r.copy()
p0 = pos.copy()


# Projective point-to-plane ICP. Reject discontinuities and grazing angles.
def arrays(i):
    yy, xx = np.indices((180, 320))
    points = (
        back(i, np.stack([xx.ravel() * 2 + 0.5, yy.ravel() * 2 + 0.5], 1))
        .reshape(180, 320, 3)
        .astype("f")
    )
    dx = np.roll(points, 2, 1) - np.roll(points, -2, 1)
    dy = np.roll(points, 2, 0) - np.roll(points, -2, 0)
    n = np.cross(dx, dy)
    n /= np.linalg.norm(n, axis=2, keepdims=True) + 1e-12
    good = (
        (points[:, :, 2] > 0.2)
        & (points[:, :, 2] < 4)
        & (np.abs(dx[:, :, 2]) < 0.06)
        & (np.abs(dy[:, :, 2]) < 0.06)
        & (np.abs(n[:, :, 2]) > 0.28)
    )
    good[:2] = False
    good[-2:] = False
    good[:, :2] = False
    good[:, -2:] = False
    points[~good] = 0
    n[~good] = 0
    return points, n


maps = [arrays(i) for i in ids]


def system(i, j, A, B, e, w):
    T = np.zeros((L, L, 6, 6))
    rhs = np.zeros((L, 6))
    for a, b, X, Y in [(i, j, A, B), (j, i, B, A)]:
        W = X * w[:, None]
        np.add.at(rhs, a, -W * e[:, None])
        for k in range(6):
            for l in range(6):
                T[:, :, k, l] = (
                    np.bincount(
                        a * L + b, weights=W[:, k] * Y[:, l], minlength=L * L
                    ).reshape(L, L)
                    + T[:, :, k, l]
                )
                T[np.arange(L), np.arange(L), k, l] += np.bincount(
                    a, weights=W[:, k] * X[:, l], minlength=L
                )
    return T, rhs


def optimize():
    global r, pos
    rows = []
    for i, j, ps, qs in E:
        if bad[i] or bad[j] or len(ps) < 9:
            continue
        src = maps[i][0][3::9, 4::9].reshape(-1, 3)
        src = src[src[:, 2] > 0]
        a = src @ r[i].T
        b = (a + pos[i] - pos[j]) @ r[j]
        K = Ks[ids[j]]
        uv = (
            (b[:, :2] / np.maximum(0.02, b[:, 2:]) * K[:2] + K[2:] + 0.5) * 0.5
        ).astype(int)
        x, y = uv.T
        ok = (x >= 0) & (x < 320) & (y >= 0) & (y < 180)
        x = x[ok]
        y = y[ok]
        a = a[ok]
        ref = maps[j][0][y, x] @ r[j].T
        n = maps[j][1][y, x] @ r[j].T
        diff = a + pos[i] - pos[j] - ref
        ok = (np.sum(diff**2, axis=1) < 0.048**2) & (np.sum(n**2, axis=1) > 0.8)
        if ok.sum() < 22:
            continue
        a, ref, n, diff = [v[ok] for v in [a, ref, n, diff]]
        e = (n * diff).sum(1)
        w = 0.66 / (1 + (e / 0.012) ** 2)
        rows.append(
            np.column_stack(
                [
                    np.full(len(e), i),
                    np.full(len(e), j),
                    n,
                    np.cross(a, n),
                    -n,
                    -np.cross(ref, n),
                    e,
                    w,
                ]
            )
        )
    require(rows, "No hay superficies compartidas.")
    u = np.vstack(rows)
    print("Refinando", len(u), "correspondencias…")
    T, h = system(
        u[:, 0].astype(int),
        u[:, 1].astype(int),
        u[:, 2:8],
        u[:, 8:14],
        u[:, -2],
        u[:, -1],
    )
    a = apply(r[I], p)
    b = apply(r[J], q)
    n = np.tile(np.eye(3), (len(I), 1))
    e = (a + pos[I] - b - pos[J]).ravel()
    A = np.column_stack([n, np.cross(np.repeat(a, 3, axis=0), n)])
    B = -np.column_stack([n, np.cross(np.repeat(b, 3, axis=0), n)])
    T1, h1 = system(I.repeat(3), J.repeat(3), A, B, e, 0.44 / (1 + (e / 0.014) ** 2))
    reg = np.tile([3.0, 3.0, 3.0, 2.0, 2.0, 1.0], L)
    H = csr_matrix((T + T1).transpose(0, 2, 1, 3).reshape(6 * L, 6 * L)) + diags(reg)
    d = spsolve(
        H,
        (h + h1).ravel()
        - reg
        * np.column_stack(
            [pos - p0, Rot.from_matrix(r @ r0.transpose(0, 2, 1)).as_rotvec()]
        ).ravel(),
    ).reshape(-1, 6)
    pos += d[:, :3]
    r = Rot.from_rotvec(d[:, 3:]).as_matrix() @ r


for _ in range(4):
    optimize()

ids, r, pos = ids[~bad], r[~bad], pos[~bad]
require(len(ids) >= 5, "Seguimiento insuficiente.")


def mapframe(ii, s=1):
    i = ids[ii]
    zz = z[i]
    mask = (zz > 0.32) & (zz < 4.5)
    d = cv.morphologyEx(
        np.where(mask, zz, 0), cv.MORPH_GRADIENT, np.ones((3, 3), np.uint8)
    )
    mask &= d < (0.034 + 0.06 * zz)
    y, x = np.where(mask[::s, ::s])
    y *= s
    x *= s
    uv = np.column_stack([2 * x + 0.5, 2 * y + 0.5])
    pts = back(i, uv) @ r[ii].T + pos[ii]
    color = cv.resize(im[i], (320, 180), interpolation=cv.INTER_AREA)[y, x, ::-1]
    return pts, color


# Estimate dominant wall directions, centre and floor from observed surfaces.
sample = np.vstack([mapframe(i, 10)[0] for i in range(len(ids))])
require(len(sample) > 100, "Sin geometría válida.")


def alignment(angle):
    xy = sample[:, :2] @ Rot.from_euler("z", angle).as_matrix()[:2, :2]
    return sum(
        np.sum(np.unique(np.round(axis / 0.035), return_counts=True)[1] ** 2)
        for axis in xy.T
    )


p0 = Rot.from_euler(
    "z", max(np.linspace(-np.pi / 4, np.pi / 4, 121), key=alignment)
).as_matrix()
low, high = np.percentile(sample @ p0, [0.4, 99.6], axis=0)
center = (high + low) / 2
center[2] = low[2]
print(f"Fusionando {len(ids)} vistas…")


def world(p):
    return ((p @ p0) - center)[:, [0, 2, 1]]


def build():
    keys = []
    pts = []
    for ii, i in enumerate(ids):
        p, c = mapframe(ii)
        v = world(p)
        ok = np.all((p @ p0 >= low - 0.12) & (p @ p0 <= high + 0.12), axis=1)
        v = v[ok]
        c = c[ok]
        ijk = np.floor(v / 0.011).astype("int64")
        key = ijk[:, 0] * 65536 * 65536 + ijk[:, 1] * 65536 + ijk[:, 2]
        a, h = np.unique(key, return_index=True)
        keys.append(a)
        pts.append(np.column_stack([v[h], c[h]]).astype("f"))
    k = np.concatenate(keys)
    P = np.vstack(pts)
    u, inv, n = np.unique(k, return_inverse=True, return_counts=True)
    values = np.stack([np.bincount(inv, weights=x) / n for x in P.T], axis=1)
    v = values[:, :3]
    c = values[:, 3:]
    tree = cKDTree(v)
    adj = tree.query_ball_point(v, 0.023, return_length=True, workers=4)
    ok = (n >= 2) & (adj > 6) | (n > 4)
    v = v[ok]
    c = c[ok]
    n = n[ok]

    return v, c


def stable(v, c):
    # A real surface should not repeatedly sit in measured free space.
    print("Comprobando oclusiones entre vistas…")
    xyz = (v[:, [0, 2, 1]] + center) @ p0.T
    votes = np.zeros(len(v), dtype=int)
    conflicts = np.zeros_like(votes)
    for j in range(0, len(ids), max(1, len(ids) // 96)):
        i = ids[j]
        local = (xyz - pos[j]) @ r[j]
        k = Ks[i]
        valid = np.where(
            (local[:, 2] > 0.32)
            & (np.abs(local[:, 0]) < local[:, 2])
            & (np.abs(local[:, 1]) < local[:, 2] * 0.65)
        )[0]
        coords = local[valid]
        uv = np.floor(
            (coords[:, :2] / coords[:, 2, None] * k[:2] + k[2:] + 0.5) * 0.5
        ).astype(int)
        x, y = uv.T
        inside = (x >= 1) & (x < 319) & (y >= 1) & (y < 179)
        keys = valid[inside]
        measured = z[i, y[inside], x[inside]]
        delta = measured - local[keys, 2]
        votes[keys] += np.abs(delta) < 0.05
        conflicts[keys] += (delta > 0.09) & (measured < 4.5)
    keep = conflicts <= np.maximum(2, votes)
    return v[keep], c[keep]


def save(v, c):
    tree = cKDTree(v)
    adj = tree.query_ball_point(v, 0.022, return_length=True, workers=4)
    ok = adj >= 5
    v = v[ok]
    c = c[ok]
    require(len(v) > 1000, "Muy pocos puntos estables.")
    a = np.arange(len(v))
    np.random.default_rng(732).shuffle(a)
    v = v[a]
    c = c[a]

    with target.open("xb") as f:
        f.write(
            (
                "ply\nformat binary_little_endian 1.0\ncomment metres X right Y up Z forward\nelement vertex %s\nproperty float x\nproperty float y\nproperty float z\nproperty uchar red\nproperty uchar green\nproperty uchar blue\nend_header\n"
                % len(v)
            ).encode()
        )
        a = np.empty(len(v), dtype=[("xyz", "<f4", 3), ("rgb", "u1", 3)])
        a["xyz"] = v
        a["rgb"] = c.round()
        a.tofile(f)

    print(f"{len(ids)} vistas · {len(v)} puntos")


save(*stable(*build()))
