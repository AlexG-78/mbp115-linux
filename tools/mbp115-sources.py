#!/usr/bin/env python3
"""mbp115-sources - re-enable third-party sources after the release upgrade (Ubuntu 26.10).

  sudo python3 tools/mbp115-sources.py            show the plan (changes nothing)
  sudo python3 tools/mbp115-sources.py --apply    apply it: asks per source, backs everything up first,
                                                   cleans up .save/.distUpgrade/.migrate, apt update
Options:
  --yes        do not ask per source
  --dir DIR    other directory (default /etc/apt/sources.list.d)
  --offline    no network check of the suites (testing only)

What it does:
  * .sources with "Enabled: no"                  -> Enabled: yes
  * .list lines "# ... disabled on upgrade"      -> active again
  * *.list.disabled whose source is not active anywhere -> new .sources file (deb822)
  * codename in Suites (noble/resolute/...)      -> newest available: <current> > resolute > noble
  * kernel/Mesa/AMD/ESM sources stay off (third-party kernels and drivers are not supported by the kit)
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.request

SKIP = re.compile(r'canonical-kernel-team|cappelikan|xanmod|kisak|greg-whiteley|grub-customizer|'
                  r'repo\.radeon\.com|esm\.ubuntu\.com|linrunner|(^|//)([a-z]{2}\.)?archive\.ubuntu\.com|'
                  r'security\.ubuntu\.com|ports\.ubuntu\.com')
JUNK = ('.save', '.distUpgrade', '.migrate', '.dpkg-old', '.dpkg-dist', '.bak')
CODENAMES = ['jammy', 'noble', 'oracular', 'plucky', 'questing', 'resolute', 'stonking', 'tenacious']
# The upgrader writes this marker in the system locale; the German alternatives match a German-locale upgrade.
MARK = re.compile(r'disabled on upgrade|deaktiviert|Upgrade auf|Aktualisierung auf', re.I)
LINE = re.compile(r'^\s*(#\s*)?(deb|deb-src)\s+(\[[^\]]*\]\s+)?(\S+)\s+(\S+)\s*([^#]*)(#.*)?$')


def codename():
    try:
        with open('/etc/os-release') as f:
            for l in f:
                if l.startswith('VERSION_CODENAME='):
                    return l.split('=', 1)[1].strip().strip('"')
    except OSError:
        pass
    return 'stonking'


TARGET = os.environ.get('MBP115_TARGET') or codename()
_probe_cache = {}


def suite_ok(uri, suite, offline):
    key = (uri, suite)
    if key in _probe_cache:
        return _probe_cache[key]
    if offline:  # test mode: pretend docker has no stonking suite
        ok = not ('docker' in uri and suite.startswith('stonking'))
    else:
        ok = False
        for name in ('InRelease', 'Release'):
            try:
                req = urllib.request.Request(f"{uri.rstrip('/')}/dists/{suite}/{name}", method='HEAD')
                with urllib.request.urlopen(req, timeout=15) as r:
                    ok = r.status == 200
            except Exception:
                ok = False
            if ok:
                break
    _probe_cache[key] = ok
    return ok


def best_suite(uri, suite, offline):
    """Raise codename suites to the newest available one; leave other suites unchanged."""
    if suite.endswith('/'):
        return suite, 'flat repo'
    base, sep, rest = suite.partition('-')
    if base not in CODENAMES:
        return suite, 'not codename-based'
    for cand in [TARGET, 'resolute', 'noble']:
        if CODENAMES.index(cand) < CODENAMES.index(base) and cand != base:
            continue  # never go back to an older codename
        s = cand + (sep + rest if sep else '')
        if suite_ok(uri, s, offline):
            return s, ('available' if s == suite else f'{suite} -> {s}')
    return suite, f'no newer codename found, keeping {suite}'


# ---------- deb822 ----------
def read_stanzas(path):
    """List of stanzas: each one is a list of lines (with line endings)."""
    with open(path, encoding='utf-8', errors='replace') as f:
        lines = f.readlines()
    stanzas, cur = [], []
    for l in lines:
        if l.strip() == '':
            if cur:
                stanzas.append(cur)
                cur = []
            stanzas.append([l])  # keep blank lines
        else:
            cur.append(l)
    if cur:
        stanzas.append(cur)
    return stanzas


def fields(stanza):
    d = {}
    last = None
    for l in stanza:
        if l.startswith('#'):
            continue
        if l[:1] in (' ', '\t') and last:
            continue  # continuation line (e.g. an embedded key)
        m = re.match(r'^([A-Za-z0-9-]+):\s*(.*)$', l.rstrip('\n'))
        if m:
            last = m.group(1).lower()
            d[last] = m.group(2).strip()
    return d


def set_field(stanza, name, value):
    for i, l in enumerate(stanza):
        if re.match(rf'^{name}:', l, re.I):
            stanza[i] = f'{name}: {value}\n'
            return
    stanza.append(f'{name}: {value}\n')


# ---------- analysis ----------
class Item:
    def __init__(self, kind, path, desc, uri, apply_fn):
        self.kind, self.path, self.desc, self.uri, self.apply_fn = kind, path, desc, uri, apply_fn


def analyse(d, offline):
    items, junk, keep_off = [], [], []
    names = sorted(os.listdir(d))
    active_uris = set()

    # 1) active files: remember the URIs that are already active
    for n in names:
        p = os.path.join(d, n)
        if n.endswith('.sources'):
            for st in read_stanzas(p):
                f = fields(st)
                if 'uris' in f and f.get('enabled', 'yes').lower() != 'no':
                    for u in f['uris'].split():
                        active_uris.add(u.rstrip('/'))
        elif n.endswith('.list'):
            with open(p, errors='replace') as fh:
                for l in fh:
                    m = LINE.match(l)
                    if m and not m.group(1):
                        active_uris.add(m.group(4).rstrip('/'))

    # 2) .sources with Enabled: no
    for n in names:
        p = os.path.join(d, n)
        if n == 'ubuntu.sources' or not n.endswith('.sources'):
            continue
        if os.path.getsize(p) == 0:
            junk.append((p, 'empty file'))
            continue
        stanzas = read_stanzas(p)
        for idx, st in enumerate(stanzas):
            f = fields(st)
            if 'uris' not in f or f.get('enabled', 'yes').lower() != 'no':
                continue
            uri = f['uris'].split()[0]
            if SKIP.search(uri) or SKIP.search(n):
                keep_off.append(f'{n}: {uri}')
                continue
            new_suites, notes = [], []
            for s in f.get('suites', '').split():
                ns, note = best_suite(uri, s, offline)
                new_suites.append(ns)
                notes.append(note)

            def ap(p=p, idx=idx, ns=' '.join(new_suites)):
                sts = read_stanzas(p)
                set_field(sts[idx], 'Enabled', 'yes')
                if ns:
                    set_field(sts[idx], 'Suites', ns)
                with open(p, 'w') as fh:
                    fh.writelines(l for s in sts for l in s)
            items.append(Item('enable', p, f"{uri}  Suites: {' '.join(new_suites)}  ({'; '.join(notes)})", uri, ap))
            active_uris.add(uri.rstrip('/'))

    # 3) .list with "disabled on upgrade"
    for n in names:
        p = os.path.join(d, n)
        if not n.endswith('.list'):
            continue
        with open(p, errors='replace') as fh:
            lines = fh.readlines()
        for i, l in enumerate(lines):
            m = LINE.match(l)
            if not (m and m.group(1) and MARK.search(m.group(7) or '')):
                continue
            uri, suite = m.group(4), m.group(5)
            if SKIP.search(uri) or SKIP.search(n):
                keep_off.append(f'{n}: {uri}')
                continue
            ns, note = best_suite(uri, suite, offline)
            newline = f"{m.group(2)} {m.group(3) or ''}{uri} {ns} {m.group(6).strip()}\n"

            def ap(p=p, i=i, newline=newline):
                with open(p, errors='replace') as fh:
                    ls = fh.readlines()
                ls[i] = newline
                with open(p, 'w') as fh:
                    fh.writelines(ls)
            items.append(Item('enable', p, f"{uri}  Suite: {ns}  ({note})", uri, ap))
            active_uris.add(uri.rstrip('/'))

    # 4) *.list.disabled -> new .sources if the source is not active anywhere
    for n in names:
        p = os.path.join(d, n)
        if not n.endswith('.list.disabled'):
            continue
        groups = {}
        with open(p, errors='replace') as fh:
            for l in fh:
                m = LINE.match(l)
                if not m:
                    continue
                # in *.list.disabled every deb line counts, commented-out ones too (the upgrade marker is localized)
                uri = m.group(4)
                opts = (m.group(3) or '').strip()[1:-1].split() if m.group(3) else []
                key = (uri, m.group(5), m.group(6).strip(), ' '.join(opts))
                groups.setdefault(key, set()).add(m.group(2))
        if not groups:
            junk.append((p, 'no entries'))
            continue
        created = False
        for (uri, suite, comps, opts), types in groups.items():
            if SKIP.search(uri) or SKIP.search(n):
                keep_off.append(f'{n}: {uri}')
                continue
            if uri.rstrip('/') in active_uris:
                continue  # already active as .sources (migrated)
            ns, note = best_suite(uri, suite, offline)
            st = [f"Types: {' '.join(sorted(types))}\n", f"URIs: {uri}\n", f"Suites: {ns}\n"]
            if comps:
                st.append(f"Components: {comps}\n")
            for o in opts.split():
                k, _, v = o.partition('=')
                if k == 'arch':
                    st.append(f"Architectures: {v.replace(',', ' ')}\n")
                elif k == 'signed-by':
                    st.append(f"Signed-By: {v}\n")
                elif k == 'trusted':
                    st.append(f"Trusted: {v}\n")
            base = n[:-len('.list.disabled')]
            target = os.path.join(d, base + '.sources')
            if os.path.exists(target):
                target = os.path.join(d, base + '-mbp115.sources')

            def ap(target=target, st=st):
                mode = 'a' if os.path.exists(target) else 'w'
                with open(target, mode) as fh:
                    if mode == 'a':
                        fh.write('\n')
                    fh.writelines(st)
            items.append(Item('new', target, f"{uri}  Suites: {ns}  ({note})  from {n}", uri, ap))
            active_uris.add(uri.rstrip('/'))
            created = True
        junk.append((p, 'replaced by .sources' if created else 'source already active or staying off'))

    # 5) backup leftovers
    for n in names:
        if n.endswith(JUNK):
            junk.append((os.path.join(d, n), 'backup from the upgrade'))
        elif n.endswith('.list') and os.path.getsize(os.path.join(d, n)) < 200:
            with open(os.path.join(d, n), errors='replace') as fh:
                if not any(LINE.match(l) for l in fh):
                    junk.append((os.path.join(d, n), 'no entries'))
    return items, junk, keep_off


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--apply', action='store_true')
    ap.add_argument('--yes', action='store_true')
    ap.add_argument('--dir', default='/etc/apt/sources.list.d')
    ap.add_argument('--offline', action='store_true')
    a = ap.parse_args()
    if a.apply and os.geteuid() != 0 and a.dir.startswith('/etc'):
        sys.exit('Run with sudo')

    print(f'Target: Ubuntu {TARGET}   Directory: {a.dir}\n')
    items, junk, keep_off = analyse(a.dir, a.offline)
    print('Sources to enable:')
    for i, it in enumerate(items, 1):
        print(f'  {i}. [{it.kind}] {os.path.basename(it.path)}: {it.desc}')
    if not items:
        print('  (nothing to do)')
    print('\nStaying off (kernel/Mesa/AMD/ESM):')
    for k in keep_off or ['(none)']:
        print(f'  - {k}')
    print('\nClean up (move to the backup):')
    for p, why in junk or [('(nothing)', '')]:
        print(f'  - {os.path.basename(p)}  {why}')

    if not a.apply:
        print('\nPlan only. To apply: sudo python3 tools/mbp115-sources.py --apply')
        return
    bk = f"/root/mbp115-sources-{time.strftime('%Y%m%d-%H%M')}" if a.dir.startswith('/etc') \
        else a.dir.rstrip('/') + '-backup'
    shutil.copytree(a.dir, os.path.join(bk, 'sources.list.d'), dirs_exist_ok=True)
    print(f'\nBackup: {bk}')
    for i, it in enumerate(items, 1):
        if not a.yes:
            ans = input(f'  {i}. Enable {it.uri}? [Y/n] ').strip().lower()
            if ans in ('n', 'no', 'nein'):  # default yes; 'nein' kept for compatibility
                print('     skipped')
                continue
        it.apply_fn()
        print(f'     ok -> {os.path.basename(it.path)}')
    os.makedirs(os.path.join(bk, 'aufgeraeumt'), exist_ok=True)
    for p, _ in junk:
        if os.path.exists(p):
            shutil.move(p, os.path.join(bk, 'aufgeraeumt', os.path.basename(p)))
    if a.dir.startswith('/etc'):
        print('\napt update ...')
        r = subprocess.run(['apt-get', 'update'], capture_output=True, text=True)
        errs = [l for l in (r.stdout + r.stderr).splitlines() if l.startswith(('E:', 'W:', 'Err:'))]
        print('\n'.join(errs) if errs else 'apt update: no errors')


if __name__ == '__main__':
    main()
