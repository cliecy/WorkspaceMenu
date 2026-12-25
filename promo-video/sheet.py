import sys
from PIL import Image
out,cols,w=sys.argv[1],int(sys.argv[2]),int(sys.argv[3]);fs=sys.argv[4:]
ims=[Image.open(f).convert('RGB') for f in fs];ims=[i.resize((w,round(i.height*w/i.width)),Image.LANCZOS) for i in ims]
h=max(i.height for i in ims);r=-(-len(ims)//cols);S=Image.new('RGB',(cols*(w+6),r*(h+6)),'#888')
for k,i in enumerate(ims):S.paste(i,(k%cols*(w+6),k//cols*(h+6)))
S.save(out)
