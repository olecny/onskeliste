"""API tests through the local server (same calls the page makes). FAKE users only."""
import json, sys, urllib.request, urllib.error
BASE = sys.argv[1]
fails = 0
def rpc(fn, **a):
    req = urllib.request.Request(f'{BASE}/rest/v1/rpc/{fn}', json.dumps(a).encode(), {'Content-Type': 'application/json'})
    try: return 200, json.loads(urllib.request.urlopen(req).read())
    except urllib.error.HTTPError as e: return e.code, json.loads(e.read())
def check(name, cond):
    global fails
    print(('PASS ' if cond else 'FAIL ') + name); fails += 0 if cond else 1

s, r = rpc('wish_login', p_name='Anna', p_password='hemmelig', p_family_code=None)
check('new name asks for family code', r.get('need_code') is True)
s, r = rpc('wish_login', p_name='Anna', p_password='hemmelig', p_family_code='feil')
check('wrong family code refused', s == 400 and 'familiekode' in r['message'])
_, A = rpc('wish_login', p_name='Anna', p_password='hemmelig', p_family_code='testkode')
_, B = rpc('wish_login', p_name='Bjørn', p_password='passord1', p_family_code='testkode')
_, C = rpc('wish_login', p_name='Cecilie', p_password='passord2', p_family_code='TESTKODE')
check('three users created', all('token' in x for x in (A, B, C)))
s, r = rpc('wish_login', p_name='anna', p_password='feilfeil')
check('wrong password refused', s == 400 and 'Feil passord' in r['message'])
s, A2 = rpc('wish_login', p_name='  anna ', p_password='hemmelig')
check('login is case/space-insensitive', A2.get('me', {}).get('id') == A['me']['id'])
a, b, c = A['token'], B['token'], C['token']

img = 'data:image/jpeg;base64,' + 'A' * 1000
_, it = rpc('wish_add_item', p_token=a, p_title='Ullsokker', p_link='www.example.com/sokker', p_note='str 38', p_price='200 kr', p_prio=True, p_image=img)
_, it2 = rpc('wish_add_item', p_token=a, p_title='Bok', p_link=None, p_note=None, p_price=None, p_prio=False, p_image='https://example.com/bok.jpg')
s, r = rpc('wish_add_item', p_token=a, p_title='X', p_link=None, p_note=None, p_price=None, p_prio=False, p_image='javascript:alert(1)')
check('bad image refused', s == 400)
s, r = rpc('wish_add_item', p_token=a, p_title='X', p_link=None, p_note=None, p_price=None, p_prio=False, p_image='data:image/jpeg;base64,' + 'A' * 400001)
check('oversized image refused', s == 400)
_, st = rpc('wish_state', p_token=b)
i1 = next(i for i in st['items'] if i['id'] == it['id'])
check('link gets https:// and image stored', i1['link'] == 'https://www.example.com/sokker' and i1['image'] == img)

s, r = rpc('wish_mark_bought', p_token=a, p_item_id=it['id'])
check('cannot buy from own list', s == 400)
s, r = rpc('wish_mark_bought', p_token=b, p_item_id=it['id'])
check('Bjørn buys sokker', s == 200)
s, r = rpc('wish_mark_bought', p_token=c, p_item_id=it['id'])
check('Cecilie can also buy the same item (hint, not a lock)', s == 200)
s, r = rpc('wish_mark_bought', p_token=c, p_item_id=it['id'])
check('same person cannot mark the same item twice', s == 400)
s, r = rpc('wish_add_gift', p_token=c, p_recipient_id=A['me']['id'], p_title='Sjokolade', p_note='Freia')
check('Cecilie adds own gift for Anna', s == 200)
s, r = rpc('wish_add_gift', p_token=a, p_recipient_id=A['me']['id'], p_title='x', p_note=None)
check('cannot add gift to self', s == 400)

_, sa = rpc('wish_state', p_token=a)
check('SECRET: Anna sees no purchases for herself', all(p['recipient_id'] != A['me']['id'] for p in sa['purchases']) and len(sa['purchases']) == 0)
_, sc = rpc('wish_state', p_token=c)
check('Cecilie sees all three purchases for Anna', len([p for p in sc['purchases'] if p['recipient_id'] == A['me']['id']]) == 3)

s, r = rpc('wish_remove_item', p_token=b, p_id=it['id'])
check("cannot remove someone else's wish", s == 400)
rpc('wish_remove_item', p_token=a, p_id=it['id'])
rpc('wish_remove_item', p_token=a, p_id=it2['id'])
_, sc = rpc('wish_state', p_token=c)
ids = {i['id']: i for i in sc['items']}
check('removed+bought wish still visible to others, marked removed', it['id'] in ids and ids[it['id']]['removed_at'])
check('removed unbought wish hidden from others', it2['id'] not in ids)
_, sa = rpc('wish_state', p_token=a)
check('owner still sees removed wishes (to restore)', len([i for i in sa['items'] if i['removed_at']]) == 2)
s, _ = rpc('wish_restore_item', p_token=a, p_id=it2['id'])
check('restore works', s == 200)

purch = next(p for p in sc['purchases'] if p['item_id'] == it['id'] and p['buyer_id'] == B['me']['id'])
s, r = rpc('wish_delete_purchase', p_token=c, p_id=purch['id'])
check("cannot undo someone else's purchase", s == 400)
s, r = rpc('wish_delete_purchase', p_token=b, p_id=purch['id'])
check('buyer can undo', s == 200)

s, r = rpc('wish_state', p_token='00000000-0000-0000-0000-000000000000')
check('bad token → 403 with code 28000', s == 403 and r['code'] == '28000')
rpc('wish_logout', p_token=c)
s, r = rpc('wish_state', p_token=c)
check('logout ends the session', s == 403)
print('ALL PASSED' if not fails else f'{fails} FAILED'); sys.exit(1 if fails else 0)
