"""Read-only source check. Exercise the iOS queries against synthetic rows in memory."""
import sqlite3, json, re
from pathlib import Path
store=(Path(__file__).resolve().parents[1] / 'Integration/native/ios-app/Poki/History/HistoryStore.swift').read_text('utf8')
def scope(name, end):
    return store.split("func "+name+"(",1)[1].split("func "+end+"(",1)[0]
db=sqlite3.connect(':memory:')
db.executescript(store.split('let schema = """',1)[1].split('"""',1)[0])
for statement in re.findall(r'sqlite3_exec\(handle, "((?:ALTER TABLE entries|CREATE UNIQUE INDEX IF NOT EXISTS entries_notification_key).*?)", nil',store):
    db.execute(statement)
def sql(part, starts):
    return next(q.strip() for q in part.split('"""')[1::2] if q.strip().startswith(starts))
apps=['com.tencent.xin','vn.com.vng.zingalo']
q=scope('indexedHistory','xiaOriginals')
f=sql(q,'AND CASE')
idx=sql(q,'SELECT id').replace(r'\(markers)','?').replace(r'\(factsFilter)',f)
raw=sql(scope('xiaOriginals','xiaEvidence'),'SELECT id').replace(r'\(appSlots)','?').replace(r'\(idSlots)','?')
latest=sql(scope('latestChatEvidence','invitationEntries'),'SELECT id')
activity=sql(scope('chatActivity','latestChatEvidence'),'SELECT lower').replace(r'\(slots)','?,?')
entries=scope('invitationEntries','travelTicketEntries')
terms=json.loads(entries.split('let terms = ',1)[1].split('let termClauses',1)[0].strip())
invite=sql(entries,'SELECT id').replace(r'\(appClauses)','(source = ? AND lower(app) IN (?))').replace(r'\(termClauses)',' OR '.join(['instr(text, ?) > 0']*len(terms)))
empty=json.dumps({'topics':[],'fields':[],'leads':[]})
facts=json.dumps({'topics':['吃饭'],'fields':[{'kind':'appointment_type','value':'吃饭'}],'leads':[]},ensure_ascii=False)
def add(app,t,body,meta=empty,kind='screen'):
    return db.execute('insert into entries (at,app,title,text,source,xia_facts) values (?,?,?,?,?,?)',(t,app,'Test',body,kind,meta)).lastrowid
for app in apps:
    full='旧页\n'+'x'*8850+'\n今晚18点在青屿酒家吃饭，已确认。'
    mid=add(app,50,full,facts)
    for t in range(100,255): add(app,t,'页面菜单')
    add(app,255,'\t\n ',empty)
    add(app,258,'内容预览',empty,'notification')
    add(app,256,'',"{broken")
    rows=list(db.execute(idx,(1,300,100000,app,'','',30)))
    assert [row[0] for row in rows]==[mid],rows
    selected=list(db.execute(invite,(1,'screen',app,*terms)))
    assert len(selected)==1 and selected[0][0]==mid and selected[0][4].endswith('已确认。')
    assert db.execute(raw,(mid,app)).fetchone()[4]==full
    assert not db.execute(raw,(mid,'cant.read')).fetchall()
    assert db.execute(latest,(app,'screen',49.999999,50.000001)).fetchone()[0]==mid
    assert db.execute(latest,(app,'notification',49.999999,50.000001)).fetchone() is None
    assert not db.execute(invite,(1,'notification',app,*terms)).fetchall()
    print('PASS',app,'155 empty summaries + corrupt row skipped, long page tail, exact source and read permissions')
assert [(a,k,t) for a,k,t in db.execute(activity,(1,300,*apps))]==[(a,k,t) for a in apps for k,t in [('notification',258),('screen',254)]]
db.execute("delete from entries where app=?", (apps[0],))
assert not db.execute(latest,(apps[0],'screen',49.999999,50.000001)).fetchall()
assert db.execute(latest,(apps[1],'screen',49.999999,50.000001)).fetchall()
assert db.execute("pragma integrity_check").fetchone()[0]=='ok'
print('PASS SQLite',sqlite3.sqlite_version, '4 app/source timestamp checks, app deletion isolation, integrity')
# The app requests pages of 120 records, stopping at 30 groups or four pages.
for app in apps:
    old = add(app, 301, "机票", json.dumps({'topics': ['机票'], 'fields': [], 'leads': []}, ensure_ascii=False))
    for m in range(244):
        add(app, 302 + m, "重复页面", facts)
    cursor = 2**63 - 1
    groups = {}
    pages = 0
    for _ in range(4):
        rows = list(db.execute(idx, (300, 610, cursor, app, '', '', 120)))
        pages += 1
        for row in rows:
            groups.setdefault(row[-1], []).append(row[0])
        if len(rows) < 120 or len(groups) >= 30:
            break
        cursor = rows[-1][0]
    assert pages == 3 and [len(x) for x in groups.values()] == [244, 1]
    assert list(groups.values())[-1] == [old]
    print("PASS pagination", app, pages, 'pages, 244 duplicates and 1 earlier ticket found')

# A rare ticket app should not be lost after 205 other apps are used more often.
ticket = 'org.example.rail'
ticket_id = add(ticket, 701, '出票成功 G1234 检票口 8B')
for m in range(205):
    for n in range(2):
        add("org.example.app" + str(m), 702 + n, '页面菜单')
sources = re.search(r'let sql = "(SELECT DISTINCT lower\(app\)[^"]+)"', scope('recentSourceIDs', 'apps')).group(1)
seen = {r[0] for r in db.execute(sources, (700,))}
assert ticket in seen and len(seen) == 206
travel = sql(scope('travelTicketEntries', 'entries'), 'SELECT id')
travel = travel.replace(r'\(clauses)', '(source = ? AND lower(app) IN (?))')
terms=json.loads(store.split('let ticketTerms = ',1)[1].splitlines()[0])
body=scope('travelTicketEntries','entries').split('let body = "',1)[1].split('"',1)[0]
broad=travel.replace(r'\(filter)', ' OR '.join([f'instr({body}, ?) > 0']*len(terms)))
def receipts(app,kind='screen'):
    return [r[0] for r in db.execute(broad,(700,kind,app,*terms))]
assert receipts(ticket)==[ticket_id] and not receipts(ticket,'notification')
change=add(ticket,705,'退票成功 车次 G1234')
long=add(ticket,706,'购票信息'+'页'*8800+'已出票 车次 G5678')
extra=add(ticket,707,'航班 VN123',kind='notification')
db.execute('update entries set notification_meta=? where id=?',('{"subtitle":"机票已确认"}',extra))
assert receipts(ticket)==[long,change,ticket_id] and receipts(ticket,'notification')==[extra]
by_id=travel.replace(r'\(filter)', 'id IN (?,?)')
assert [r[0] for r in db.execute(by_id,(700,'screen',ticket,change,extra))]==[change]
assert not list(db.execute(by_id,(700,'screen','org.example.other',change,long)))
db.execute('update entries set notification_preview=1 where id=?',(extra,))
assert receipts(ticket,'notification')==[]
assert db.execute(by_id,(700,'screen',ticket,change,long)).fetchone()[4].endswith('G5678')
print("PASS trip backfill + exact saved IDs, long page, cancellation, notification subtitle, preview and source isolation")
# Execute the production selection and paging predicates, including the live ID path.
follow = sql(scope('followEntries','entries'), 'SELECT id')
def selected(sources, before=2**63-1, ids=None, since=800):
    clauses = ' OR '.join(['(source = ? AND lower(app) IN (?))'] * len(sources))
    restriction = '' if ids is None else 'AND id IN (' + ','.join('?' for _ in ids) + ')'
    query = follow.replace(r'\(clauses)', clauses).replace(r'\(scope)', restriction)
    args = [since, before, *(value for pair in sources for value in pair), *(ids or [])]
    return list(db.execute(query,args))
app = 'org.example.parcels'
capture = [('screen',apps[1]),('notification',app)]
old = add(app,799,'快递已签收',kind='notification')
other = add(app,801,'未经许可的页面')
request = add(apps[1].upper(),802,'Ngày mai tôi sẽ gửi báo giá cho bạn')
parcel = add(app,803,'您的快递已到站\n运单号 SF123456789',kind='notification')
preview = add(app,804,'快递已取件',kind='notification')
db.execute('update entries set notification_preview=1 where id=?',(preview,))
sparse = add(apps[1],805,'')
db.execute("update entries set title='' where id=?",(sparse,))
huge = add(apps[1],806,'字'*16385)
tail = add(apps[1],807,'页'*15900+'\n我：回办公室把星澜项目报价发给你')
assert [r[0] for r in selected(capture)] == [tail,parcel,request]
assert selected(capture)[0][4].endswith('星澜项目报价发给你')
assert [r[0] for r in selected(capture,ids=[old,request,other,parcel,preview,sparse,huge])] == [parcel,request]
assert [r[0] for r in selected(capture[1:],ids=[request,parcel])] == [parcel]
assert not selected([('notification',apps[1])],ids=[request,parcel])
ids = [add(apps[1],900+i,'菜单') for i in range(181)]
first = selected(capture)
second = selected(capture,before=first[-1][0])
assert len(first)==160
assert [r[0] for r in first+second] == ids[::-1]+[tail,parcel,request]
db.execute('delete from entries where id=?',(parcel,))
assert not selected(capture,ids=[parcel])
assert db.execute('pragma integrity_check').fetchone()[0]=='ok'
print('PASS follow-ups: saved IDs, channel isolation, previews, 48 KiB limit, long tail, pagination, deletion')
db.close()
