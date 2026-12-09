"""Derive unreviewed, textbook-constrained foot display candidates from named bones.

Never changes source catalog coordinates or anatomy buffers. Nail folds, skin colour
borders and wrist creases are not segmented in this model; those limits are explicit.
Run with the workspace Python (numpy and Pillow).
"""
import hashlib
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

PROJECT = Path(__file__).resolve().parents[1]
MODEL = PROJECT / "ContentSource/tcm-3d/public"
ATLAS = json.loads((MODEL / "models/atlas.json").read_text())
PARTS = {p["name"].lower(): p for p in ATLAS["parts"]}
LESSONS = json.loads((PROJECT / "Docs/CommercialHold/2026-10-24/textbook-lessons.json").read_text())
BOOK = {p["code"]: p for p in LESSONS["lessons"]}
CATALOG = json.loads((PROJECT / "App/Resources/Acupoints/jicio-acupoints.json").read_text())
CAT = {p["code"]: p for p in CATALOG["points"]}
CHUNKS = {}


def geometry(part):
    if part["chunk"] not in CHUNKS:
        CHUNKS[part["chunk"]] = (MODEL / ATLAS["chunks"][part["chunk"]]["url"].lstrip("/")).read_bytes()
    data = CHUNKS[part["chunk"]]
    vertices = np.frombuffer(data, dtype="<f4", count=part["vertexCount"] * 3, offset=part["positions"]).reshape(-1, 3).astype(float)
    faces = np.frombuffer(data, dtype="<u4", count=part["indexCount"], offset=part["indices"]).reshape(-1, 3)
    return vertices, faces


def unit(v):
    return v / np.linalg.norm(v)


class Bone:
    def __init__(self, name):
        self.part = PARTS[name.lower()]
        self.v, self.faces = geometry(self.part)
        self.c = self.v.mean(axis=0)
        _, vectors = np.linalg.eigh(np.cov((self.v - self.c).T))
        self.axis = vectors[:, -1]
        if self.axis[2] < 0:
            self.axis *= -1  # distal towards the toes (+Z)
        d = (self.v - self.c) @ self.axis
        self.t = (d - d.min()) / (d.max() - d.min())
        self.length = d.max() - d.min()

    def section(self, t, width=0.05):
        chosen = self.v[np.abs(self.t - t) <= width]
        if not len(chosen):
            chosen = self.v[np.argsort(np.abs(self.t - t))[:8]]
        return (chosen.min(axis=0) + chosen.max(axis=0)) / 2

    def neck(self):
        # Geometric head/shaft candidate, not a palpated joint depression.
        sections = []
        for t in np.linspace(0.65, 0.88, 16):
            v = self.v[np.abs(self.t - t) < 0.035]
            if len(v) >= 5:
                c = v.mean(axis=0)
                r = v - c - np.outer((v - c) @ self.axis, self.axis)
                sections.append((np.quantile(np.linalg.norm(r, axis=1), .8), t))
        t = min(sections)[1] if sections else .8
        return self.section(t)


skin_part = next(p for p in ATLAS["parts"] if p["id"] == "FJ2810")
SKIN, FACES = geometry(skin_part)
SKIN_HASH = hashlib.sha256(SKIN.astype("<f4").tobytes() + FACES.astype("<u4").tobytes()).hexdigest()


def surface(seed, outward, side):
    """Cast from an internal named landmark onto only that hand's skin."""
    outward = unit(outward)
    tri = SKIN[FACES]
    hand = ((tri[:, :, 0] * side > .02).all(axis=1)
            & (tri[:, :, 1] > -.01).all(axis=1) & (tri[:, :, 1] < .18).all(axis=1))
    ids = np.flatnonzero(hand)
    a, b, c = tri[hand].transpose(1, 0, 2)
    e1, e2 = b - a, c - a
    h = np.cross(np.broadcast_to(outward, e2.shape), e2)
    det = np.einsum("ij,ij->i", e1, h)
    inv = np.divide(1., det, out=np.zeros_like(det), where=np.abs(det) > 1e-10)
    s = seed - a
    u = np.einsum("ij,ij->i", s, h) * inv
    q = np.cross(s, e1)
    v = q @ outward * inv
    t = np.einsum("ij,ij->i", e2, q) * inv
    good = (np.abs(det) > 1e-10) & (u >= -1e-7) & (v >= -1e-7) & (u + v <= 1.0000001) & (t > -.00001) & (t < .06)
    if not good.any():
        raise ValueError(f"No local foot skin intersection for {seed} / {outward}; do not guess")
    k = np.flatnonzero(good)[np.argmin(t[good])]
    p = seed + outward * t[k]
    n = unit(np.cross(e1[k], e2[k]))
    if n @ outward < 0:
        n *= -1
    return p, n, int(ids[k])


WIKI = {m: 'https://ja.wikipedia.org/wiki/' + name for m, name in [
    ('ST','足の陽明胃経'),('SP','足の太陰脾経'),('BL','足の太陽膀胱経'),
    ('KI','足の少陰腎経'),('GB','足の少陽胆経'),('LR','足の厥陰肝経')]}
# These OCR sections have no machine-readable code. Associate by printed TOC, sequence,
# and the complete location/taking description; retain this explicit editorial mapping.
raw = (PROJECT / 'ContentSource/Textbooks/経絡経穴.md').read_text().splitlines()
for code, needle in [('SP4','第1中足骨底内侧の遠位'),('BL64','第5中足骨粗面の遠位'),('KI2','舟状骨粗面の下方')]:
    n = next(i for i,line in enumerate(raw) if needle in line)
    BOOK[code] = {'startLine': n-1, 'endLine': n+7, 'locationText': raw[n], 'editorialOCRMapping': True}
records, diagnostics = [], []
NAMES = ['big toe','second toe','third toe','fourth toe','little toe']
ORDINAL = ['first','second','third','fourth','fifth']
DORSAL = np.array([0.,1.,0.]); ANTERIOR = np.array([0.,0.,1.])

for sign, side in [(1,'left'),(-1,'right')]:
    mt = [Bone(f'{side} {n} metatarsal bone') for n in ORDINAL]
    pp = [Bone(f'Proximal phalanx of {side} {n}') for n in NAMES]
    dp = [Bone(f'Distal phalanx of {side} {n}') for n in NAMES]
    tibia, fibula, calcaneus, cuboid = [Bone(f'{side} {n}') for n in ['tibia','fibula','calcaneus','cuboid bone']]
    nav = Bone(f'Navicular bone of {side} foot')
    intermediate = Bone(f'{side} intermediate cuneiform bone')
    medial = mt[0].section(.5) - mt[4].section(.5); medial[1]=0; medial=unit(medial)
    lateral = -medial
    medtip = tibia.v[np.argmin(tibia.v[:,1])]
    lattip = fibula.v[np.argmin(fibula.v[:,1])]
    footskin = SKIN[(SKIN[:,0]*sign>.02)&(SKIN[:,1]<.12)]
    # Provided textbook line 623: medial malleolus tip -> plantar surface = 3 B-cun.
    cun = (medtip[1] - footskin[:,1].min()) / 3
    navtub = nav.v[np.argmax(nav.v @ medial)]

    def section(name, height):
        b=Bone(f'{side} {name}')
        tri=b.v[b.faces]; rows=[]
        for j,k in [(0,1),(1,2),(2,0)]:
            a,c=tri[:,j],tri[:,k]; mask=(a[:,1]-height)*(c[:,1]-height)<0
            a,c=a[mask],c[mask]
            rows.append(a+(c-a)*((height-a[:,1])/(c[:,1]-a[:,1]))[:,None])
        points=np.concatenate(rows)
        if len(points)<3: raise ValueError(f'No tendon section {name} at {height}')
        return points.mean(axis=0), b, points

    def add(code,seed,direction,bones,validation,limits=None):
        seed=np.array(seed); p,n,face=surface(seed,direction,sign); book=BOOK[code]
        evidence={'id':'foot-textbook-bone-v1:'+code,'region':'footAnkle',
            'summary':book['locationText'],'limitations':limits or '骨・腱と皮膚から求めた配置候補。触診の陥凹・赤白肉際・拍動・肢位の最終照合は未完了。',
            'textbookStartLine':book['startLine'],'textbookEndLine':book['endLine'],
            'textbookLocation':book['locationText'],'sources':[WIKI[code[:2]]],
            'landmarkIDs':[b.part['id'] for b in bones],'reviewStatus':'anatomicalCandidateUnreviewed',
            'sourceSkinGeometrySHA256':SKIN_HASH,'validation':validation}
        if book.get('editorialOCRMapping'):
            evidence['sourceConflict']='OCRで経穴コード欠落。目次・前後の番号・部位・取り方を照合してこの本文へ対応。抽出教科書データの自動照合済み状態は変更していない。'
        if code in ['KI5','KI6']:
            evidence['proportionalMeasure']={'sourceLine':623,'medialMalleolusToSoleBCun':3,'modelOneCunMM':float(cun*1000)}
            evidence['limitations']+=' 内果尖〜足底3寸の骨度から当該モデルの1寸を比例計算。実人体の取穴を保証しない。'
        if code=='BL64': evidence['sourceConflict']='Wikipediaの粗面後方という記述とは異なる。提供教科書の粗面遠位・前縁を優先。'
        if code=='ST42': evidence['sourceConflict']='Wikipediaの第2・第3中足骨底間とは異なる。提供教科書の第2中足骨底と中間楔状骨間を優先。'
        records.append({'key':f'{code}:{sign}','target':{'position':p.tolist(),'normal':n.tolist(),'meshId':'FJ2810','faceIndex':face,'registration':evidence}})
        old=next(l for l in CAT[code]['locations'] if l['side']==side)['positionSource']
        diagnostics.append({'code':code,'side':side,'old':old,'position':p.tolist(),'seed':seed.tolist(),'normal':n.tolist(),'shiftMM':float(np.linalg.norm(p-old)*1000),'evidence':evidence})

    for code,digit,direction in [('SP1',0,medial),('LR1',0,lateral),('ST45',1,lateral),('GB44',3,lateral),('BL67',4,lateral)]:
        b=dp[digit]; d=unit(direction-b.axis*(direction@b.axis))
        add(code,b.section(.25),d+DORSAL,[b],{'toe':NAMES[digit],'surface':'medialNail' if code=='SP1' else 'lateralNail'},
            '対応する足指と内外側を修正。爪甲角・指寸1分はモデルで特定できず、爪周囲の精密位置は暫定。')
    for code,b,d,kind in [('SP2',pp[0],medial,'distal'),('SP3',mt[0],medial,'proximal'),('BL66',pp[4],lateral,'distal'),('BL65',mt[4],lateral,'proximal')]:
        add(code,b.section(.05) if kind=='distal' else b.neck(),d,[b],{'surface':'medial' if code.startswith('SP') else 'lateral','jointSide':kind})
    for code,i,j,web in [('ST43',1,2,False),('ST44',1,2,True),('GB42',3,4,False),('GB43',3,4,True),('LR2',0,1,True)]:
        bones=pp if web else mt
        seed=(bones[i].section(.05)+bones[j].section(.05))/2 if web else (bones[i].neck()+bones[j].neck())/2
        add(code,seed,DORSAL,[bones[i],bones[j]],{'surface':'dorsal','between':[i+1,j+1],'jointSide':'distal' if web else 'proximal'})
    add('SP4',mt[0].section(.18),medial,[mt[0]],{'surface':'medial','baseSide':'distal'})
    add('BL64',mt[4].section(.2),lateral,[mt[4]],{'surface':'lateral','baseSide':'distal'})
    add('BL63',cuboid.c,lateral-DORSAL,[cuboid],{'surface':'plantarLateral'})
    add('ST42',(mt[1].section(.02)+intermediate.section(.95))/2,DORSAL,[mt[1],intermediate],{'surface':'dorsal','joint':'MT2-intermediate-cuneiform'})
    add('LR3',(mt[0].section(.2)+mt[1].section(.2))/2,DORSAL,[mt[0],mt[1]],{'surface':'dorsal','between':[1,2]})
    add('GB41',(mt[3].section(.2)+mt[4].section(.2))/2,DORSAL+lateral*.3,[mt[3],mt[4]],{'surface':'dorsal','between':[4,5]},'第4・第5中足骨底の遠位の候補。第5指伸筋腱外側縁の個別照合は未完了。')
    web=(pp[1].section(.05)+pp[2].section(.05))/2
    heel=calcaneus.v[np.argmin(calcaneus.v[:,2])]
    add('KI1',web*2/3+heel/3,-DORSAL,[pp[1],pp[2],calcaneus],{'surface':'plantar','webToHeelFraction':1/3},'教科書の第2・第3指間のみずかき〜踵の1/3を骨指標へ対応。足指屈曲時の最陥凹部は静止モデルで未確認。')
    add('KI2',navtub,medial-DORSAL,[nav],{'surface':'medialInferiorNavicular'})
    add('SP5',(navtub+medtip)/2,medial+ANTERIOR*.3,[nav,tibia],{'surface':'medial','joint':'malleolus-navicular'})
    for code,tip,d,bone in [('KI3',medtip,medial,tibia),('BL60',lattip,lateral,fibula)]:
        ach,ab,pts=section('calcaneal tendon',tip[1])
        # Use the tendon edge facing the malleolus, rather than its posterior skin.
        edge=pts[np.argmin(np.linalg.norm(pts-tip,axis=1))]
        add(code,(tip+edge)/2,d,[bone,ab],{'surface':'medial' if code=='KI3' else 'lateral','malleolusHeight':float(tip[1])})
        if code=='KI3': ki3seed=(tip+edge)/2
    seed=ki3seed.copy();seed[1]-=cun
    add('KI5',seed,medial,[tibia,calcaneus],{'surface':'medial','inferiorBCun':1})
    seed=medtip.copy();seed[1]-=cun
    add('KI6',seed,medial,[tibia,calcaneus],{'surface':'medial','inferiorBCun':1})
    ach,ab,pts=section('calcaneal tendon',(medtip[1]+calcaneus.v[:,1].max())/2)
    anterior_edge=pts[np.argmax(pts[:,2])]
    seed=(ach+anterior_edge)/2
    add('KI4',seed,medial,[calcaneus,ab],{'surface':'medial','relation':'aboveCalcaneusAnteriorAchilles'},'踵骨上方・アキレス腱付着部前内側の候補。付着部の境界と触診陥凹は未確定。')
    calc_top=calcaneus.v[np.argmin(np.linalg.norm(calcaneus.v-lattip,axis=1))]
    add('BL62',(lattip+calc_top)/2,lateral,[fibula,calcaneus],{'surface':'lateral','relation':'inferiorLateralMalleolus'})
    seed=calcaneus.c.copy();seed[2]=np.quantile(calcaneus.v[:,2],.2);seed[1]=np.quantile(calcaneus.v[:,1],.25)
    add('BL61',seed,lateral,[calcaneus],{'surface':'lateral','relation':'belowBL60Calcaneus'},'踵骨外側下部の候補。赤白肉際と踵骨隆起前下方の触診境界は未確認。')
    # The malleolar tip lies distal to the joint: use the anterior distal tibial
    # rim to locate the anterior ankle level, then slice both extensor tendons.
    distal_tibia=tibia.v[tibia.v[:,1] < tibia.v[:,1].min() + (tibia.v[:,1].max()-tibia.v[:,1].min())*.13]
    rim=distal_tibia[distal_tibia[:,2]>np.quantile(distal_tibia[:,2],.8)]
    ankle_y=rim[:,1].mean()
    ehl,eb,_=section('extensor hallucis longus',ankle_y)
    edl,db,_=section('extensor digitorum longus',ankle_y)
    ta,tb,ta_points=section('tibialis anterior',ankle_y)
    ta_medial=ta_points[np.argmax(ta_points @ medial)]
    add('ST41',(ehl+edl)/2,ANTERIOR,[eb,db],{'surface':'anteriorAnkle','betweenTendons':['EHL','EDL']})
    add('LR4',ta_medial,ANTERIOR+medial,[tb,tibia],{'surface':'anteromedialAnkle','tendonSide':'medialTA'})
    edl_low,db,_=section('extensor digitorum longus',(lattip[1]+calc_top[1])/2)
    add('GB40',(lattip+edl_low)/2,lateral+ANTERIOR,[fibula,db],{'surface':'anterolateralAnkle'},'外果前下方の骨・腱の間の候補。長指伸筋腱外側の触診陥凹は未確認。')

out={'schemaVersion':1,'id':'foot-textbook-bone-v1','reviewStatus':'unreviewed','source':LESSONS['source'],
     'skinGeometrySHA256':SKIN_HASH,'method':'Textbook constraints mapped to named foot bones and ankle tendons; candidates remain unreviewed','points':records}
(PROJECT/'ContentSource/tcm-3d/app/foot-landmark-anchors.json').write_text(json.dumps(out,ensure_ascii=False,indent=2)+'\n')
(PROJECT/'Docs/FOOT_PLACEMENT_AUDIT.json').write_text(json.dumps({'source':LESSONS['source'],'footPlacements':diagnostics},ensure_ascii=False,indent=2)+'\n')
lines=['# 足・足関節の位置照合（2026-10-21）','','提供教科書『新版 経絡経穴概論 第2版』を基準に33穴・左右66点を骨・腱に対応させた未審査の3D配置候補。カタログの原座標と解剖モデルは変更していない。爪甲角・赤白肉際・触診陥凹・拍動は未確定。','','内果尖〜足底3寸（原文623行）から、このモデルの1寸を比例計算。KI5・KI6に使用。SP4・BL64・KI2はOCRでコードが欠落しており、目次・番号順・本文で編集対応したことを記録。BL64とST42はWikipediaとの部位表記の違いがあり提供教科書を優先。','','| 経穴 | 部位 | 原文行 | 移動量 左/右 mm |','|---|---|---|---|']
for row in diagnostics[:33]:
    e=row['evidence']; other=next(r for r in diagnostics if r['code']==row['code'] and r['side']=='right')
    lines.append(f"| {row['code']} {CAT[row['code']]['name']} | {e['summary']} | {e['textbookStartLine']}–{e['textbookEndLine']} | {row['shiftMM']:.1f} / {other['shiftMM']:.1f} |")
lines += ['','移動量は元データとの差であり精度の指標ではない。全身の取穴精度が確認済みという意味ではない。','']+[f'- [{m}]({url})' for m,url in WIKI.items()]
(PROJECT/'Docs/FOOT_PLACEMENT_REVIEW.md').write_text('\n'.join(lines)+'\n')
print(f'Generated {len(records)} foot/ankle candidates')

# Orthographic model inspection; red candidate / grey original, with bone outlines.
canvas=Image.new('RGB',(2200,1100),'#f4f8f7');draw=ImageDraw.Draw(canvas)
font=ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial.ttf',17)
small=ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial.ttf',13)
views=[('Left dorsum','left',(0,2),1,1),('Left sole','left',(0,2),1,-1),('Left medial','left',(2,1),0,-1),('Right dorsum','right',(0,2),1,1)]
for panel,(title,side,axes,depth,facing) in enumerate(views):
    sign=1 if side=='left' else -1
    draw.text((panel*550+25,20),title,font=font,fill='#163d3a')
    xx,yy=axes
    lo=np.array([.025,-.01,-.09]);hi=np.array([.185,.13,.155])
    if side=='right':lo[0],hi[0]=-.185,-.025
    scale=min(490/(hi[xx]-lo[xx]),900/(hi[yy]-lo[yy]))
    def project(v):return (panel*550+30+(v[xx]-lo[xx])*scale,80+(hi[yy]-v[yy])*scale)
    tri=SKIN[FACES];keep=(tri[:,:,0]*sign>.02).all(axis=1)&(tri[:,:,1]<.13).all(axis=1)
    faces=tri[keep]
    for t in faces[np.argsort(faces[:,:,depth].mean(axis=1)*facing)]:
        normal=unit(np.cross(t[1]-t[0],t[2]-t[0]));shade=int(217+20*abs(normal[depth]))
        draw.polygon([project(v) for v in t],fill=(shade,shade-8,shade-16))
    for part in ATLAS['parts']:
        if part['system']!='skeletal' or side not in part['name'].lower() or part['bounds'][0][1]>.13:continue
        vs,fs=geometry(part)
        for f in fs[::4]:
            if vs[f,1].max()>.14:continue
            pts=[project(v) for v in vs[f]];draw.line(pts+[pts[0]],fill='#a2b6c0',width=1)
    rows=[r for r in diagnostics if r['side']==side]
    for row in rows:
        if row['normal'][depth]*facing<-.1:continue
        p=project(row['position']);old=project(row['old'])
        draw.line([old,p],fill='#a6aeb0',width=1)
        draw.line([(old[0]-3,old[1]-3),(old[0]+3,old[1]+3)],fill='#777777',width=2)
        draw.ellipse((p[0]-4,p[1]-4,p[0]+4,p[1]+4),fill='#b42635')
        draw.text((p[0]+5,p[1]-14),row['code'],font=small,fill='#7d1523')
draw.text((25,1045),'Red: textbook / bone candidate   Grey cross: original    All 66 placements remain unreviewed.',font=font,fill='#163d3a')
canvas.save(PROJECT/'Docs/Screenshots/foot-placement-anatomy-audit.png')
