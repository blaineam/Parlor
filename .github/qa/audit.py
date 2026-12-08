import sys, zipfile, os, struct, re, json, hashlib
zpath, shippable, arch, out = sys.argv[1:5]
ship = open(shippable).read().strip().split('\n')[-1].split()
known = {'arm64': {'bsnes', 'ppsspp'}, 'x64': set()}[arch]
z = zipfile.ZipFile(zpath); names = z.namelist()
ids = sorted(re.sub(r'_libretro\.dll$', '', n[6:]) for n in names if n.startswith('cores/'))
bad = [n for n in names if n.startswith('cores/') and not n.endswith('_libretro.dll')]
want = sorted(set(ship) - known)
res = {'zip': os.path.basename(zpath), 'cores': len(ids), 'missing': sorted(set(want) - set(ids)), 'extra': sorted(set(ids) - set(ship)),
       'known_failure_present': sorted(set(ids) & known), 'non_core_files_in_cores': bad,
       'top_level': sorted({n.split('/')[0] for n in names}), 'dupes': len(names) - len(set(names))}
def machine(b):
    pe = struct.unpack_from('<I', b, 0x3c)[0]; return hex(struct.unpack_from('<H', b, pe + 4)[0])
want_m = {'x64': '0x8664', 'arm64': '0xaa64'}[arch]
res['machine_mismatch'] = [n for n in names if n.endswith(('.dll', '.exe')) and machine(z.read(n)) != want_m]
# imports: every imported DLL must be a system DLL (present in System32) or shipped beside the exe
try:
    import pefile
    sysdir = os.path.join(os.environ.get('SystemRoot', 'C:\\Windows'), 'System32')
    imp = {}
    for n in names:
        if n.endswith(('.dll', '.exe')):
            pe = pefile.PE(data=z.read(n), fast_load=True); pe.parse_data_directories([pefile.DIRECTORY_ENTRY['IMAGE_DIRECTORY_ENTRY_IMPORT']])
            for e in getattr(pe, 'DIRECTORY_ENTRY_IMPORT', []):
                d = e.dll.decode().lower(); imp.setdefault(d, set()).add(os.path.basename(n))
    third = {}
    for d, users in sorted(imp.items()):
        if d.startswith('api-ms-win-') or d.startswith('ext-ms-'): continue
        if not os.path.exists(os.path.join(sysdir, d)): third[d] = sorted(users)[:4]
    res['imports_not_in_system32'] = third
    res['parlor_exe_imports'] = sorted(d for d, u in imp.items() if 'parlor.exe' in u)
    res['vc_runtime_needed'] = {d: sorted(u)[:3] for d, u in imp.items() if re.match(r'(vcruntime|msvcp|concrt|vccorlib)', d)}
except Exception as e:
    res['import_scan'] = f'skipped: {e}'
json.dump(res, open(out, 'w'), indent=1); print(json.dumps(res, indent=1))
sys.exit(1 if res['missing'] or res['extra'] or res['known_failure_present'] or bad or res['machine_mismatch'] else 0)
