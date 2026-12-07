"""Lightweight 3D preview exporter for the launcher's 60 FPS audio-synced viewport.

Produces two tiny binary formats in <game>/coop_skins/work/previews/:
  emote_<id>.panim   22 main CoD4 body bones (3x3 rot + pos per frame) + fps (~40-120 KB)
  <skin>.pmesh       <=1400 skin-colored triangles in bone-local bind space (~30 KB)

The launcher's inline C# viewport skins the selected .pmesh with the active .panim at 60 FPS,
locked directly to the MCI audio playback clock (millisecond-accurate beat sync).
"""
import io
import os
import struct
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import gltfio  # noqa: E402
import retarget  # noqa: E402
import skinenv  # noqa: E402

PREVIEW_BONES = [
    'j_mainroot',
    'j_spinelower',
    'j_spineupper',
    'j_spine4',
    'j_neck',
    'j_head',
    'j_clavicle_le',
    'j_shoulder_le',
    'j_elbow_le',
    'j_wrist_le',
    'j_clavicle_ri',
    'j_shoulder_ri',
    'j_elbow_ri',
    'j_wrist_ri',
    'j_hip_le',
    'j_knee_le',
    'j_ankle_le',
    'j_ball_le',
    'j_hip_ri',
    'j_knee_ri',
    'j_ankle_ri',
    'j_ball_ri',
]
PREVIEW_INDEX = {n: i for i, n in enumerate(PREVIEW_BONES)}


def _cod_to_preview_bone(cod, bone_idx):
    """Walk up cod.parents until we hit one of PREVIEW_BONES (e.g. fingers -> wrist)."""
    cur = int(bone_idx)
    while cur >= 0:
        nm = cod.names[cur]
        if nm in PREVIEW_INDEX:
            return PREVIEW_INDEX[nm]
        cur = cod.parents[cur]
    return 0


def _cod_bind_world(cod):
    """Compute bind-pose world (R[B,3,3], P[B,3]) and name->index dict for CodSkel."""
    n = len(cod.names)
    R = [np.eye(3) for _ in range(n)]
    P = [np.zeros(3) for _ in range(n)]
    for i in range(n):
        p = cod.parents[i]
        if p < 0:
            R[i] = cod.lrot[i].copy()
            P[i] = cod.lpos[i].copy()
        else:
            R[i] = R[p] @ cod.lrot[i]
            P[i] = P[p] + R[p] @ cod.lpos[i]
    by_name = {nm: i for i, nm in enumerate(cod.names)}
    return R, P, by_name


def export_panim(cod, poses, out_path, fps=30.0):
    """Write emote_<id>.panim from retargeted CoD4 poses (W[F,B,3,3], P[F,B,3])."""
    W, P = poses
    F = int(P.shape[0])
    if F <= 0:
        return None
    by_name = {nm: i for i, nm in enumerate(cod.names)}
    cod_idx = [by_name.get(nm, 0) for nm in PREVIEW_BONES]
    nb = len(PREVIEW_BONES)
    buf = bytearray()
    buf += struct.pack('<4sHHf', b'PANM', nb, F, float(fps))
    for f in range(F):
        for ci in cod_idx:
            r = W[f, ci]
            p = P[f, ci]
            buf += struct.pack('<12f',
                               float(r[0, 0]), float(r[0, 1]), float(r[0, 2]),
                               float(r[1, 0]), float(r[1, 1]), float(r[1, 2]),
                               float(r[2, 0]), float(r[2, 1]), float(r[2, 2]),
                               float(p[0]), float(p[1]), float(p[2]))
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, 'wb') as fp:
        fp.write(buf)
    return out_path


def _load_glb_image(g, mat_idx):
    """Return (PIL Image RGB or None, fallback (r,g,b)) for a glTF material (including sibling work/images/*.dds)."""
    mats = g.j.get('materials') or []
    if mat_idx is None or mat_idx < 0 or mat_idx >= len(mats):
        return None, (168, 174, 182)
    mat = mats[mat_idx]
    pbr = mat.get('pbrMetallicRoughness') or {}
    fac = pbr.get('baseColorFactor', [1.0, 1.0, 1.0, 1.0])
    fb = (int(min(255, max(0, fac[0] * 255))),
          int(min(255, max(0, fac[1] * 255))),
          int(min(255, max(0, fac[2] * 255))))
    try:
        from PIL import Image
        # 1. Check sibling work/images/<mat_name>_col.dds (OAT / rebind.py layout: "mc/mtl_coop_luigi_0" -> "coop_luigi_0_col.dds")
        mname = mat.get('name', '')
        if mname:
            clean = mname.split('/')[-1]
            if clean.startswith('mtl_'):
                clean = clean[4:]
            img_dir = os.path.join(os.path.dirname(g.dir), 'images')
            for cand in (os.path.join(img_dir, clean + '_col.dds'),
                         os.path.join(img_dir, clean + '.dds'),
                         os.path.join(img_dir, clean + '_col.png')):
                if os.path.isfile(cand):
                    return Image.open(cand).convert('RGB'), fb
        # 2. Check embedded glTF baseColorTexture
        bct = pbr.get('baseColorTexture')
        if bct:
            texs = g.j.get('textures') or []
            imgs = g.j.get('images') or []
            ti = bct.get('index')
            if ti is not None and ti < len(texs):
                src = texs[ti].get('source')
                if src is not None and src < len(imgs):
                    img_def = imgs[src]
                    if 'bufferView' in img_def:
                        raw, _ = g.bufferview(img_def['bufferView'])
                        return Image.open(io.BytesIO(raw)).convert('RGB'), fb
                    if 'uri' in img_def:
                        p = os.path.join(g.dir, img_def['uri'])
                        if os.path.isfile(p):
                            return Image.open(p).convert('RGB'), fb
    except Exception:
        pass
    return None, fb


def export_pmesh(glb_path, cod, out_path, max_tris=2000):
    """Convert a CoD4-rigged .glb (from model_export/ or COD_BODY) into a solid, watertight .pmesh."""
    g = gltfio.Gltf(glb_path)
    cod_R, cod_P, by_name = _cod_bind_world(cod)

    # Exact glTF -> CoD4 tag_origin space transform (matches CodSkel to 0.000 units)
    root = g.name_to_node.get('tag_origin')
    inv_root = np.linalg.inv(g.world(root)) if root is not None else np.eye(4)

    # Build skin joint -> preview bone index map
    skins = g.j.get('skins') or []
    joint_to_pbone = {}
    if skins:
        for ji, node_idx in enumerate(skins[0].get('joints') or []):
            nm = g.nodes[node_idx].get('name', '')
            ci = by_name.get(nm)
            joint_to_pbone[ji] = _cod_to_preview_bone(cod, ci) if ci is not None else 0

    bind_R = [cod_R[by_name.get(nm, 0)] for nm in PREVIEW_BONES]
    bind_P = [cod_P[by_name.get(nm, 0)] for nm in PREVIEW_BONES]

    world_verts = []   # CoD4 bind-pose world XYZ (for clean spatial clustering)
    vert_bone = []     # dominant preview bone index
    raw_tris = []      # (i0, i1, i2, r, g, b)

    for mesh in g.j.get('meshes') or []:
        for prim in mesh.get('primitives') or []:
            attrs = prim.get('attributes') or {}
            if 'POSITION' not in attrs:
                continue
            pos = g.accessor(attrs['POSITION']).astype(np.float64)
            # Transform into exact CoD4 tag_origin bind space
            pos_cod = (inv_root[:3, :3] @ pos.T).T + inv_root[:3, 3]

            uv = g.accessor(attrs['TEXCOORD_0']).astype(np.float32) if 'TEXCOORD_0' in attrs else None
            joints = g.accessor(attrs['JOINTS_0']) if 'JOINTS_0' in attrs else None
            weights = g.accessor(attrs['WEIGHTS_0']).astype(np.float32) if 'WEIGHTS_0' in attrs else None

            if 'indices' in prim:
                idx = g.accessor(prim['indices']).reshape(-1).astype(np.int32)
            else:
                idx = np.arange(len(pos_cod), dtype=np.int32)
            tris = idx[:(len(idx) // 3) * 3].reshape(-1, 3)

            im, fb = _load_glb_image(g, prim.get('material'))
            pix = np.asarray(im) if im is not None else None
            ih, iw = (pix.shape[0], pix.shape[1]) if pix is not None else (0, 0)

            v_base = len(world_verts)
            for vi in range(len(pos_cod)):
                pb = 0
                if joints is not None and weights is not None:
                    best_k = int(np.argmax(weights[vi]))
                    pb = joint_to_pbone.get(int(joints[vi, best_k]), 0)
                world_verts.append(pos_cod[vi])
                vert_bone.append(pb)

            for t in tris:
                i0, i1, i2 = int(t[0]), int(t[1]), int(t[2])
                r, gr, b = fb
                if pix is not None and uv is not None:
                    u = float((uv[i0, 0] + uv[i1, 0] + uv[i2, 0]) / 3.0) % 1.0
                    v = float((uv[i0, 1] + uv[i1, 1] + uv[i2, 1]) / 3.0) % 1.0
                    px = min(iw - 1, max(0, int(u * iw)))
                    py = min(ih - 1, max(0, int(v * ih)))
                    r, gr, b = int(pix[py, px, 0]), int(pix[py, px, 1]), int(pix[py, px, 2])
                raw_tris.append((v_base + i0, v_base + i1, v_base + i2, r, gr, b))

    if not raw_tris:
        return None

    # Spatial vertex-clustering decimation (keeps a solid, connected low-poly mesh with ZERO holes!)
    world_arr = np.asarray(world_verts, dtype=np.float64)
    grid = 0.0
    if len(raw_tris) > max_tris:
        # Pick grid cell size adaptively until triangle count <= max_tris
        for g_try in (0.8, 1.2, 1.6, 2.2, 3.0, 4.0):
            cell_map = {}
            v_remap = [0] * len(world_arr)
            for vi in range(len(world_arr)):
                key = (vert_bone[vi], int(round(world_arr[vi, 0] / g_try)),
                       int(round(world_arr[vi, 1] / g_try)), int(round(world_arr[vi, 2] / g_try)))
                if key not in cell_map:
                    cell_map[key] = len(cell_map)
                v_remap[vi] = cell_map[key]
            kept = sum(1 for a, b, c, *_ in raw_tris if v_remap[a] != v_remap[b] and v_remap[b] != v_remap[c] and v_remap[a] != v_remap[c])
            grid = g_try
            if kept <= max_tris:
                break

    if grid > 0.0:
        cell_sum = {}
        cell_cnt = {}
        cell_bone = {}
        cell_idx = {}
        v_remap = [0] * len(world_arr)
        for vi in range(len(world_arr)):
            key = (vert_bone[vi], int(round(world_arr[vi, 0] / grid)),
                   int(round(world_arr[vi, 1] / grid)), int(round(world_arr[vi, 2] / grid)))
            if key not in cell_idx:
                cid = len(cell_idx)
                cell_idx[key] = cid
                cell_sum[cid] = world_arr[vi].copy()
                cell_cnt[cid] = 1
                cell_bone[cid] = vert_bone[vi]
            else:
                cid = cell_idx[key]
                cell_sum[cid] += world_arr[vi]
                cell_cnt[cid] += 1
            v_remap[vi] = cell_idx[key]
        merged_world = [cell_sum[cid] / cell_cnt[cid] for cid in range(len(cell_idx))]
        merged_bone = [cell_bone[cid] for cid in range(len(cell_idx))]
        filtered_tris = []
        seen_t = set()
        for a, b, c, r, gr, bl in raw_tris:
            na, nb_, nc = v_remap[a], v_remap[b], v_remap[c]
            if na == nb_ or nb_ == nc or na == nc:
                continue
            tk = (na, nb_, nc)
            if tk in seen_t:
                continue
            seen_t.add(tk)
            filtered_tris.append((na, nb_, nc, r, gr, bl))
    else:
        merged_world = list(world_arr)
        merged_bone = vert_bone
        filtered_tris = raw_tris

    # Compact to referenced vertices and transform into bone-local space: R_bind^T * (v - P_bind)
    remap = {}
    verts_out = []
    tris_out = []
    for i0, i1, i2, r, gr, bl in filtered_tris:
        ni = []
        for old_i in (i0, i1, i2):
            if old_i not in remap:
                remap[old_i] = len(verts_out)
                pb = merged_bone[old_i]
                loc = bind_R[pb].T @ (merged_world[old_i] - bind_P[pb])
                verts_out.append((float(loc[0]), float(loc[1]), float(loc[2]), pb))
            ni.append(remap[old_i])
        tris_out.append((ni[0], ni[1], ni[2], r, gr, bl))

    buf = bytearray()
    buf += struct.pack('<4sHH', b'PMSH', len(verts_out), len(tris_out))
    for lx, ly, lz, pb in verts_out:
        buf += struct.pack('<3fH', lx, ly, lz, pb)
    for i0, i1, i2, r, gr, bl in tris_out:
        buf += struct.pack('<3H3B', i0, i1, i2, r, gr, bl)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, 'wb') as fp:
        fp.write(buf)
    return out_path


def build_all(emote_lib_dirs=None):
    """Generate .panim for every emote (library + staged) and .pmesh for every skin + stock soldier."""
    skinenv.ensure_all()
    cod = retarget.CodSkel(skinenv.COD_BODY)
    pv_dir = os.path.join(skinenv.WORK, 'previews')
    os.makedirs(pv_dir, exist_ok=True)

    # 1. Meshes: stock soldier + all staged skins in model_export/*.glb
    n_mesh = 0
    if os.path.isfile(skinenv.COD_BODY):
        p = export_pmesh(skinenv.COD_BODY, cod, os.path.join(pv_dir, '_soldier.pmesh'))
        if p:
            print('pmesh:', p, flush=True)
            n_mesh += 1
    mexp = os.path.join(skinenv.WORK, 'model_export')
    if os.path.isdir(mexp):
        for fn in sorted(os.listdir(mexp)):
            if fn.lower().endswith('.glb'):
                stem = os.path.splitext(fn)[0]
                p = export_pmesh(os.path.join(mexp, fn), cod, os.path.join(pv_dir, '%s.pmesh' % stem))
                if p:
                    print('pmesh:', p, flush=True)
                    n_mesh += 1

    # 2. Animations: every folder in emote_lib_dirs + every staged emote JSON
    dirs = list(emote_lib_dirs or [])
    for cand in (os.path.join(skinenv.GAME, 'coop_skins', 'emotes'),
                 os.path.join(os.path.dirname(skinenv.GAME), 'cod4-coop', 'coop_skins', 'emotes')):
        if os.path.isdir(cand) and cand not in dirs:
            dirs.append(cand)

    done_ids = set()
    n_anim = 0
    for d in dirs:
        for sub in sorted(os.listdir(d)):
            sp = os.path.join(d, sub)
            if not os.path.isdir(sp):
                continue
            eid = sub.lower()
            if eid in done_ids:
                continue
            files = sorted(os.listdir(sp))
            pick = lambda exts: [os.path.join(sp, f) for f in files if f.lower().endswith(exts)]
            anims = pick(('.ueanim',))
            anims = sorted(anims, key=lambda f: (not ('loop' in os.path.basename(f).lower()),
                                                 ('intro' in os.path.basename(f).lower() or 'start' in os.path.basename(f).lower()),
                                                 not ('cmm' in os.path.basename(f).lower()))) or pick(('.glb', '.gltf', '.fbx', '.bvh'))
            if not anims:
                continue
            skel = pick(('.uemodel',))[0] if pick(('.uemodel',)) else None
            try:
                clip = retarget.load_clip(anims[0], skel)
                spec, poses = retarget.retarget(clip, cod, loop=True, fingers=False)
                out = os.path.join(pv_dir, 'emote_%s.panim' % eid)
                export_panim(cod, poses, out, fps=spec[1])
                print('panim:', out, '(%d frames @ %.0f fps)' % (spec[0], spec[1]), flush=True)
                done_ids.add(eid)
                n_anim += 1
            except BaseException as exc:
                print('skip panim %s: %s' % (eid, exc), flush=True)

    print('OK preview3d: %d meshes, %d anims' % (n_mesh, n_anim), flush=True)


if __name__ == '__main__':
    build_all(sys.argv[1:])
