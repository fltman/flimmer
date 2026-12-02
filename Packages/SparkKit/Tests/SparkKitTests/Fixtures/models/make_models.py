"""Writes small glTF 2.0 test models: a textured cube (.glb), a two-material mesh (.glb) and a
cube with everything embedded as base64 data URIs (.gltf). Pure Python, no downloads."""
import json, struct, zlib, base64, sys, os

def png(w, h, pixel):
    rows = b''.join(b'\x00' + b''.join(bytes(pixel(x, y)) for x in range(w)) for y in range(h))
    def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b'')

def checker(x, y):  # warm orange / deep teal checker, 8 px squares
    return (232, 128, 48, 255) if ((x // 8) + (y // 8)) % 2 == 0 else (24, 96, 112, 255)

def pad(b, byte=b'\x00'):
    return b + byte * ((4 - len(b) % 4) % 4)

# A unit cube: 6 faces x 4 vertices with per-face normals and UVs.
FACES = [((1, 0, 0), (0, 0, -1), (0, 1, 0)), ((-1, 0, 0), (0, 0, 1), (0, 1, 0)),
         ((0, 1, 0), (1, 0, 0), (0, 0, -1)), ((0, -1, 0), (1, 0, 0), (0, 0, 1)),
         ((0, 0, 1), (1, 0, 0), (0, 1, 0)), ((0, 0, -1), (-1, 0, 0), (0, 1, 0))]
def cube():
    pos, nor, uv, idx = [], [], [], []
    for n, u, v in FACES:
        base = len(pos)
        for su, sv in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            pos.append(tuple(0.5 * (n[i] + su * u[i] + sv * v[i]) for i in range(3)))
            nor.append(n); uv.append(((su + 1) / 2, 1 - (sv + 1) / 2))
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    return pos, nor, uv, idx

class Builder:
    def __init__(self): self.bin = b''; self.views = []; self.accessors = []
    def view(self, data, target=None):
        self.bin = pad(self.bin); off = len(self.bin); self.bin += data
        v = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
        if target: v["target"] = target
        self.views.append(v); return len(self.views) - 1
    def accessor(self, values, comp, kind, target=None, minmax=False):
        fmt = {5126: 'f', 5123: 'H', 5125: 'I'}[comp]
        flat = [c for v in values for c in (v if isinstance(v, tuple) else (v,))]
        a = {"bufferView": self.view(struct.pack('<%d%s' % (len(flat), fmt), *flat), target), "componentType": comp,
             "count": len(values), "type": kind}
        if minmax:
            n = len(values[0]); a["min"] = [min(v[i] for v in values) for i in range(n)]; a["max"] = [max(v[i] for v in values) for i in range(n)]
        self.accessors.append(a); return len(self.accessors) - 1

def glb(doc, binary):
    j = pad(json.dumps(doc, separators=(',', ':')).encode(), b' '); b = pad(binary)
    return b'glTF' + struct.pack('<II', 2, 12 + 8 + len(j) + 8 + len(b)) + struct.pack('<I', len(j)) + b'JSON' + j + struct.pack('<I', len(b)) + b'BIN\x00' + b

def textured_cube(embedded_gltf=False):
    pos, nor, uv, idx = cube(); B = Builder()
    P = B.accessor(pos, 5126, "VEC3", 34962, True); N = B.accessor(nor, 5126, "VEC3", 34962); T = B.accessor(uv, 5126, "VEC2", 34962)
    I = B.accessor(idx, 5123, "SCALAR", 34963)
    tex = png(32, 32, checker)
    doc = {"asset": {"version": "2.0", "generator": "flimmer make_models.py"}, "scene": 0, "scenes": [{"nodes": [0]}],
           "nodes": [{"name": "Kub", "mesh": 0, "rotation": [0.1530459, 0.3696438, 0.0633927, 0.9145181]}],
           "meshes": [{"name": "Kub", "primitives": [{"attributes": {"POSITION": P, "NORMAL": N, "TEXCOORD_0": T}, "indices": I, "material": 0}]}],
           "materials": [{"name": "Rutor", "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicFactor": 0, "roughnessFactor": 0.6}}],
           "textures": [{"source": 0, "sampler": 0}], "samplers": [{"magFilter": 9728, "minFilter": 9728}]}
    if embedded_gltf:
        doc["images"] = [{"uri": "data:image/png;base64," + base64.b64encode(tex).decode()}]
        doc["bufferViews"] = B.views; doc["accessors"] = B.accessors
        doc["buffers"] = [{"byteLength": len(B.bin), "uri": "data:application/octet-stream;base64," + base64.b64encode(B.bin).decode()}]
        return json.dumps(doc, indent=1).encode()
    img = B.view(tex)
    doc["images"] = [{"bufferView": img, "mimeType": "image/png"}]
    doc["bufferViews"] = B.views; doc["accessors"] = B.accessors; doc["buffers"] = [{"byteLength": len(pad(B.bin))}]
    return glb(doc, B.bin)

def two_material():
    # A pedestal: a box (stone grey) with a pyramid on top (glossy red), one mesh, two primitives.
    pos, nor, uv, idx = cube(); B = Builder()
    box = [(x * 1.2, y * 0.4 - 0.2, z * 1.2) for x, y, z in pos]
    P0 = B.accessor(box, 5126, "VEC3", 34962, True); N0 = B.accessor(nor, 5126, "VEC3", 34962); I0 = B.accessor(idx, 5123, "SCALAR", 34963)
    apex = (0, 0.9, 0); c = [(-0.5, 0, -0.5), (0.5, 0, -0.5), (0.5, 0, 0.5), (-0.5, 0, 0.5)]
    ppos, pnor, pidx = [], [], []
    for i in range(4):  # sides, flat normals (no indices shared)
        a, b = c[i], c[(i + 1) % 4]
        e1 = [b[k] - a[k] for k in range(3)]; e2 = [apex[k] - a[k] for k in range(3)]
        n = (e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2], e1[0] * e2[1] - e1[1] * e2[0])
        l = sum(v * v for v in n) ** 0.5; n = tuple(-v / l for v in n)
        base = len(ppos); ppos += [a, b, apex]; pnor += [n] * 3; pidx += [base, base + 2, base + 1]
    P1 = B.accessor(ppos, 5126, "VEC3", 34962, True); N1 = B.accessor(pnor, 5126, "VEC3", 34962); I1 = B.accessor(pidx, 5123, "SCALAR", 34963)
    doc = {"asset": {"version": "2.0", "generator": "flimmer make_models.py"}, "scene": 0, "scenes": [{"nodes": [0]}],
           "nodes": [{"name": "Piedestal", "children": [1]}, {"mesh": 0, "translation": [0, 0.1, 0]}],
           "meshes": [{"name": "Piedestal", "primitives": [
               {"attributes": {"POSITION": P0, "NORMAL": N0}, "indices": I0, "material": 0},
               {"attributes": {"POSITION": P1, "NORMAL": N1}, "indices": I1, "material": 1}]}],
           "materials": [{"name": "Sten", "pbrMetallicRoughness": {"baseColorFactor": [0.55, 0.56, 0.58, 1], "metallicFactor": 0, "roughnessFactor": 0.9}},
                         {"name": "Lack", "pbrMetallicRoughness": {"baseColorFactor": [0.8, 0.1, 0.12, 1], "metallicFactor": 0.1, "roughnessFactor": 0.25}}],
           "bufferViews": B.views, "accessors": B.accessors, "buffers": [{"byteLength": len(pad(B.bin))}]}
    return glb(doc, B.bin)

out = sys.argv[1] if len(sys.argv) > 1 else '.'
for name, data in [("rutig-kub.glb", textured_cube()), ("piedestal.glb", two_material()), ("rutig-kub-inbaddad.gltf", textured_cube(True))]:
    open(os.path.join(out, name), 'wb').write(data); print(name, len(data), 'bytes')
