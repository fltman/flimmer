#!/usr/bin/env python3
"""Makes the lookup cubes the app's preview uses to show an HDR film in SDR the way the render
makes it (SparkKit `HDRVideo`; videoproducer `server/src/lib/hdr.ts`).

For each kind of HDR (HLG; PQ mastered at 1000 and at 4000 nits, and PQ without a mastering
display, which swscale takes as 10 000 nits) a lattice of N^3 colours in the HDR signal is
written as a lossless 10-bit 4:4:4 HEVC film with the kind's tags and metadata, mapped to
SDR by the RENDER's ffmpeg with the render's own scale options (swscale, intent=perceptual,
full range out as the server's thumbnail), and read back as 16-bit RGB. Each cube is N^3 RGB
bytes (rounded from 16 bits), red fastest, as raw DEFLATE: Packages/SparkKit/Sources/SparkKit/
Resources/hdr-to-sdr-<kind>.lut.

Nothing is fetched. Needs two ffmpegs that are already here:
  --lattice-ffmpeg  one with `geq` and `libx265` to write the lattice (default: ffmpeg on PATH)
  --render-ffmpeg   the one whose mapping is copied (default: Vendor/ffmpeg/ffmpeg, the app's;
                    ffmpeg 8.0.1 and 8.1.3 gave the same bytes)
  --work            a folder for the lattice films (default: a new one under Tools/../.build-hdr)

Run it again when the render's options change (`sdrColorOptions` in the server's lib/hdr.ts),
then `swift test --filter HDRVideoTests` with VP set.
"""
import argparse, os, shutil, struct, subprocess, sys, tempfile, zlib

N = 33
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'Packages', 'SparkKit', 'Sources', 'SparkKit', 'Resources')
DISPLAY = ':master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)'
KINDS = {
    'hlg': ('arib-std-b67', ''),
    'pq1000': ('smpte2084', DISPLAY + 'L(10000000,1)'),
    'pq4000': ('smpte2084', DISPLAY + 'L(40000000,1)'),
    'pq10000': ('smpte2084', ''),
}
# The server's options for an HDR video (lib/hdr.ts, `sdrColorOptions('video', hdr, true, 'pc')`).
SCALE = ('scale=in_primaries=bt2020:in_transfer={trc}:in_color_matrix=bt2020:in_range=tv:'
         'out_primaries=bt709:out_transfer=bt709:out_color_matrix=bt709:out_range=pc:intent=perceptual')


def run(cmd):
    result = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    if result.returncode != 0:
        sys.exit(f'failed: {" ".join(cmd[:3])} …\n{result.stderr.decode()[-800:]}')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--lattice-ffmpeg', default=shutil.which('ffmpeg') or 'ffmpeg')
    ap.add_argument('--render-ffmpeg', default=os.path.join(ROOT, 'Vendor', 'ffmpeg', 'ffmpeg'))
    ap.add_argument('--work')
    ap.add_argument('--out', default=OUT)
    a = ap.parse_args()
    work = a.work or tempfile.mkdtemp(prefix='hdr-luts-', dir=ROOT)
    os.makedirs(work, exist_ok=True)
    w = N * N
    try:
        for kind, (trc, meta) in KINDS.items():
            film = os.path.join(work, f'lattice-{kind}.mov')
            raw = os.path.join(work, f'lattice-{kind}.rgb48')
            # Pixel (x, y) of the lattice is r = x % N, g = x // N, b = y: the cube's order.
            graph = (f"color=c=black:s={w}x{N}:r=1:d=1,format=gbrp16le,"
                     f"geq=r='mod(X\\,{N})/({N}-1)*65535':g='floor(X/{N})/({N}-1)*65535':b='Y/({N}-1)*65535',"
                     f"setparams=color_primaries=bt2020:color_trc={trc}:colorspace=gbr:range=pc,"
                     f"scale=out_color_matrix=bt2020:out_range=tv:in_primaries=bt2020:out_primaries=bt2020:in_transfer={trc}:out_transfer={trc},"
                     f"format=yuv444p10le")
            run([a.lattice_ffmpeg, '-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', graph, '-frames:v', '1',
                 '-c:v', 'libx265', '-tag:v', 'hvc1', '-x265-params',
                 f'log-level=error:lossless=1:colorprim=bt2020:transfer={trc}:colormatrix=bt2020nc:range=limited{meta}',
                 '-color_primaries', 'bt2020', '-color_trc', trc, '-colorspace', 'bt2020nc', '-color_range', 'tv', film])
            run([a.render_ffmpeg, '-hide_banner', '-loglevel', 'error', '-y', '-i', film, '-frames:v', '1',
                 '-vf', SCALE.format(trc=trc) + ',format=rgb48le', '-f', 'rawvideo', raw])
            data16 = open(raw, 'rb').read()
            if len(data16) != w * N * 6:
                sys.exit(f'{kind}: {len(data16)} bytes, not {w * N * 6}')
            values = struct.unpack(f'<{len(data16) // 2}H', data16)
            data = bytes(min(255, (v * 255 + 32767) // 65535) for v in values)
            comp = zlib.compressobj(9, zlib.DEFLATED, -15)
            packed = comp.compress(data) + comp.flush()
            with open(os.path.join(a.out, f'hdr-to-sdr-{kind}.lut'), 'wb') as f:
                f.write(packed)
            print(f'{kind}: {len(packed)} bytes')
    finally:
        if not a.work:
            shutil.rmtree(work, ignore_errors=True)


if __name__ == '__main__':
    main()
