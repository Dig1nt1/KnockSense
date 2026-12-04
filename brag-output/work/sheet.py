import sys
from PIL import Image, ImageDraw
fs=sys.argv[2:]; out=sys.argv[1]
ims=[Image.open(f).resize((640,360)) for f in fs]
cols=3; rows=(len(ims)+cols-1)//cols
S=Image.new('RGB',(cols*640, rows*380),'white'); d=ImageDraw.Draw(S)
for i,(im,f) in enumerate(zip(ims,fs)):
    x=(i%cols)*640; y=(i//cols)*380; S.paste(im,(x,y+20)); d.text((x+6,y+4),f.split('/')[-1],fill='black')
S.save(out)
