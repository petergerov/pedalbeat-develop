# An original demo song ("Open Road") as one type-1 MIDI file: drums (+ shaker), bass, chords, melody with lyrics
# (all written for the website's import demo, docs/index.html #import).
#   python3 Tools/web-demo/make-demo-song.py "build/Open Road.mid"
# Then, in the iOS simulator (plug-in in the app's process), PEDALBEAT_DEMO=<that file> with PEDALBEAT_SHOW=
# edit / play / video (MainView): the screenshots import-1…3.jpg and the screen recording import-demo.mp4
# (cut with ffmpeg: the import and Edit Song at normal speed, the playing at double speed).
import struct, sys
PPQ=480; BAR=4*PPQ; BPM=112
def vlq(n):
    b=[n&0x7F]; n>>=7
    while n: b.insert(0,(n&0x7F)|0x80); n>>=7
    return bytes(b)
def track(events):  # events: (tick, bytes) ; sorted with note-offs first
    events.sort(key=lambda e:(e[0], 0 if (e[1][0]&0xF0)==0x80 else 1))
    out=b''; last=0
    for t,d in events: out+=vlq(t-last)+d; last=t
    out+=vlq(0)+b'\xff\x2f\x00'
    return b'MTrk'+struct.pack('>I',len(out))+out
def note(ev,ch,t,p,v,l):
    ev.append((t,bytes([0x90|ch,p,v]))); ev.append((t+l,bytes([0x80|ch,p,0])))
def meta(ev,t,typ,data): ev.append((t,bytes([0xff,typ])+vlq(len(data))+data))
# Form: (name, bars, chords per bar)
G,Em,C,D,Am=('G',[43,47,50]),('Em',[40,47,55]),('C',[48,52,55]),('D',[50,54,57]),('Am',[45,52,57])
verse=[G,G,Em,Em,C,C,D,D]; chorus=[C,D,G,Em,C,D,G,G]
form=[('intro',2,[G,D]),('verse',8,verse),('chorus',8,chorus),('verse',8,verse),('chorus',8,chorus),('chorus',8,chorus),('end',2,[G,G])]
dr=[];bs=[];ch=[];me=[];meta0=[]
meta(meta0,0,0x51,struct.pack('>I',60000000//BPM)[1:]); meta(meta0,0,0x58,bytes([4,2,24,8])); meta(meta0,0,0x03,b'Open Road')
bs.append((0,bytes([0xC1,33]))); ch.append((0,bytes([0xC2,25]))); me.append((0,bytes([0xC3,73])))
verse_words=[("Morning light on the highway",0),("Coffee cold and the radio on",0),("Every mile is a new song",0),("Every town is a place to belong",0)]
chorus_words=[("Open road, take me home",1),("Under the wide blue sky",1),("Open road, let me roam",1),("Till the sun says goodbye",1)]
mel_v=[67,69,71,67,64,62,64,67]; mel_c=[72,71,69,67,72,74,71,67]
t=0
for name,bars,chords in form:
    for b in range(bars):
        bt=t+b*BAR; last=(b==bars-1) and name not in('end',)
        _,tri=chords[b]; root=tri[0]
        # drums
        if name=='end':
            if b==0:
                note(dr,9,bt,49,120,PPQ); note(dr,9,bt,36,120,PPQ)
                for k in range(4): note(dr,9,bt+k*PPQ,42,70,PPQ//2)
                note(dr,9,bt+PPQ,38,100,PPQ//2); note(dr,9,bt+3*PPQ,38,100,PPQ//2)
            else:
                note(dr,9,bt,49,127,BAR); note(dr,9,bt,36,127,PPQ)
        elif name=='intro' and b==0:
            note(dr,9,bt,49,115,BAR); note(dr,9,bt,36,110,PPQ)
            for k in range(4): note(dr,9,bt+k*PPQ,44,60,PPQ//2)
        elif last or name=='intro':
            # fill: first half groove, then toms
            note(dr,9,bt,36,110,PPQ//2); note(dr,9,bt,42,80,PPQ//2); note(dr,9,bt+PPQ,38,100,PPQ//2); note(dr,9,bt+PPQ//2,42,70,PPQ//2)
            for k,p in enumerate([38,38,50,50,47,47,45,43]):
                note(dr,9,bt+2*PPQ+k*PPQ//4,p,95+k*3,PPQ//4)
        else:
            hat=51 if name=='chorus' else 42
            if b==0: note(dr,9,bt,49,115,PPQ)
            for k in range(8):
                if not(b==0 and k==0): note(dr,9,bt+k*PPQ//2,hat,85 if k%2==0 else 60,PPQ//2)
            kicks=[0,2*PPQ+PPQ//2] if name!='chorus' else [0,PPQ+PPQ//2,2*PPQ,3*PPQ+PPQ//2]
            if name=='intro': kicks=[0,2*PPQ]
            for k in kicks: note(dr,9,bt+k,36,105,PPQ//2)
            note(dr,9,bt+PPQ,38,105,PPQ//2); note(dr,9,bt+3*PPQ,38,105,PPQ//2)
            if name in('verse','chorus'):
                for k in range(16): note(dr,9,bt+k*PPQ//4,82,70 if k%4==0 else 45,PPQ//4)
        # bass
        if name=='end':
            if b==0:
                for k in range(4): note(bs,1,bt+k*PPQ,root-12,95,PPQ-20)
            else: note(bs,1,bt,(43-12),100,BAR)
        else:
            pat=[0,PPQ,2*PPQ,2*PPQ+PPQ//2,3*PPQ] if name=='chorus' else [0,PPQ+PPQ//2,2*PPQ,3*PPQ]
            for k in pat:
                p=root-12
                if k==3*PPQ and name=='chorus': p+=7
                note(bs,1,bt+k,p,95,PPQ//2-10)
        # chords: strummed quarter notes
        for k in range(4 if name!='end' or b==0 else 1):
            for j,p in enumerate([root]+[x+12 for x in tri]):
                note(ch,2,bt+k*PPQ+j*10,p,80 if k%2==0 else 62,(PPQ if name!='end' or b==0 else BAR)-30)
    # melody + lyrics (sung in verses and choruses, 4 lines of 2 bars)
    if name in('verse','chorus'):
        words=verse_words if name=='verse' else chorus_words; mel=mel_v if name=='verse' else mel_c
        for line,(text,_) in enumerate(words):
            lt=t+line*2*BAR
            syl=text.split()
            step=(2*BAR-PPQ)//len(syl)
            for i,w in enumerate(syl):
                at=lt+i*step
                meta(me,at,0x05,(w+' ').encode())
                note(me,3,at,mel[(i+line)%len(mel)]+(0 if name=='verse' else 0),90,step-20)
    t+=bars*BAR
# end of song: all tracks end together
hdr=b'MThd'+struct.pack('>IHHH',6,1,5,PPQ)
open(sys.argv[1],'wb').write(hdr+track(meta0)+track(dr)+track(bs)+track(ch)+track(me))
print('bars',t//BAR)
