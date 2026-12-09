#!/usr/bin/env python3
"""AAB / APK size by component (compressed and uncompressed). usage: size-report.py <file.aab|file.apk> ..."""
import re, sys, zipfile, collections
def group(n):
    m = re.search(r'lib/([^/]+)/lib(.+?)_libretro\.so$', n)
    if m: return 'core:' + m.group(2)
    if re.search(r'lib/[^/]+/lib(parlor_jni|c\+\+_shared)\.so$', n): return 'native: ' + n.rsplit('/', 1)[1]
    if n.endswith('.so'): return 'native: other .so'
    m = re.search(r'assets/(starter|skins|homebrew)/', n)
    if m: return 'assets/' + m.group(1)
    if 'assets/' in n: return 'assets/other (systems.json, credits, looks)'
    if n.endswith('.dex'): return 'dex (Kotlin/Compose/AndroidX, after R8)'
    if re.search(r'/res/|^res/', n) or n.endswith('resources.pb') or n.endswith('resources.arsc'): return 'res + resources table'
    if n.startswith('META-INF') or '/META-INF/' in n or 'BUNDLE-METADATA' in n: return 'metadata/signing'
    return 'other'
for f in sys.argv[1:]:
    z = zipfile.ZipFile(f); agg = collections.defaultdict(lambda: [0, 0, 0])
    import os
    for i in z.infolist():
        if i.is_dir(): continue
        g = group(i.filename); a = agg[g]; a[0] += i.compress_size; a[1] += i.file_size; a[2] += 1
    tc = sum(a[0] for a in agg.values()); tu = sum(a[1] for a in agg.values())
    print(f"\n### {os.path.basename(f)}: file {os.path.getsize(f):,} bytes; entries compressed {tc:,}, uncompressed {tu:,}\n")
    print("| Component | Files | Compressed | Uncompressed | % of compressed |\n|---|---:|---:|---:|---:|")
    cores = [(k, v) for k, v in agg.items() if k.startswith('core:')]
    for k, v in sorted(agg.items(), key=lambda kv: -kv[1][0]):
        print(f"| {k} | {v[2]} | {v[0]:,} | {v[1]:,} | {100*v[0]/max(tc,1):.1f}% |")
    cc = sum(v[0] for _, v in cores)
    print(f"\nAll {len(cores)} cores together: {cc:,} compressed ({100*cc/max(tc,1):.1f}%).")
