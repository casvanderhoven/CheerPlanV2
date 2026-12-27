import collections, gzip, sys, xml.etree.ElementTree as E

XSI = '{http://www.w3.org/2001/XMLSchema-instance}type'
name = lambda t: t.split('}')[-1]
C = collections.Counter
kinds, manage, paths, locs, causes, vehicles, status, prob, attrs, periods, combos = (C() for _ in range(11))
shown = C()
size = 0

def walk(e, path=''):
    for c in e:
        p = path + '/' + name(c.tag)
        yield p, c
        yield from walk(c, p)

def dump(e, depth=0):
    text = (e.text or '').strip()
    a = {name(k): v for k, v in e.attrib.items()}
    print('  ' * depth + name(e.tag), a or '', text[:160])
    for c in list(e)[:12]: dump(c, depth + 1)

for _, s in E.iterparse(gzip.open(sys.argv[1])):
    if name(s.tag) != 'situation': continue
    types = []
    for r in s:
        if name(r.tag) != 'situationRecord': continue
        t = r.get(XSI).split(':')[-1]
        kinds[t] += 1
        found = {p: c for p, c in walk(r)}
        for p in found: paths[p] += 1
        text = lambda end: next((c.text for p, c in found.items() if p.endswith(end)), None)
        m = text('/roadOrCarriagewayOrLaneManagementType') or text('/generalNetworkManagementType') or ''
        manage[t, m] += 1
        types.append(t + ':' + m)
        status[text('/validityStatus'), text('/operatorActionStatus')] += 1
        prob[text('/probabilityOfOccurrence')] += 1
        for p, c in found.items():
            if p.endswith('ype') and 'vehicle' in p.lower(): vehicles[m, c.text] += 1
            if p.endswith('/causeType') or p.endswith('PublicEventType'.replace('P', 'p')): causes[t, c.text] += 1
            if 'eriod' in p: periods[p] += 1
            if c.get(XSI): locs[t, m, p, c.get(XSI)] += 1
            if 'srsName' in c.attrib: attrs[name(c.tag), c.get('srsName')] += 1
        key = (t, m)
        if shown[key] < 1 or (m in ('roadClosed', 'carriagewayClosures') and shown[key] < 3):
            shown[key] += 1
            print('=== example', key)
            dump(r)
    combos[' + '.join(sorted(set(types)))] += 1
    s.clear()

for title, c in [('kinds', kinds), ('management', manage), ('status', status), ('probability', prob), ('vehicles', vehicles), ('causes', causes),
                 ('periods', periods), ('locations', locs), ('srs', attrs), ('situations', combos), ('paths', paths)]:
    print('\n#####', title)
    for k, v in c.most_common(110 if title == 'paths' else 35): print(v, k)
