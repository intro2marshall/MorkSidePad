from pathlib import Path
import subprocess as sp,struct,sys,os,time
root=Path(__file__).resolve().parents[1]
os.chdir(root)
a=[str(root/'tools/platform-tools/adb'),'-d']
def target():
 return sp.check_output(a+['shell','getprop ro.product.device; dumpsys window | grep mCurrentFocus= | head -1'],text=True,timeout=5)
def valid():
 t=target()
 return t.startswith('liuqin') and any(v in t for v in ('local.macextend/local.macextend.MainActivity','local.padside.touch/local.padside.touch.DisplayActivity'))
assert valid()
child=sp.Popen([str(root/'build/verify-dpi')],stdin=sp.PIPE, stdout=sp.PIPE,text=True)
try:
 report=child.stdout.readline().strip()
 print(report,flush=True)
 assert report.startswith('READY') and valid() and child.poll() is None
 # Only the known test markers are sampled. No screenshot is written.
 raw=sp.check_output(a+['exec-out','screencap'],timeout=6)
 w,h,fmt=struct.unpack_from('<III',raw)
 off=len(raw)-w*h*4
 print('Receiver pixels',w,h,'format',fmt,'header size',off,flush=True)
 assert (w,h)==(2880,1800) and off in (12,16,20,24) and fmt in (1,2,5)
 def mint(x,y):
  pos=off+4*(y*w+x)
  red,green,blue=raw[pos:pos+3]
  if fmt==5:red,blue=blue,red
  return green>148 and blue>122 and green>red+43
 def span(x,y,dx,dy,limit):
  hit=[i for i in range(-limit,limit+1) if mint(x+dx*i,y+dy*i)]
  if not hit:return 0
  return max(hit)-min(hit)+1
 pointsX,pointsY=map(int,report.split()[1].split('x'))
 scaleX,scaleY=w/pointsX,h/pointsY
 center=(round(((pointsX+1)//2-98)*scaleX),round((pointsY//2)*scaleY))
 width=span(*center,1,0,round(58*scaleX))
 height=span(*center,0,1,round(58*scaleY))
 print('100 pt × 100 pt marker measured in panel pixels:',width,height)
 assert abs(width-100*scaleX)<=2 and abs(height-100*scaleY)<=2
 for x in (round(32*scaleX),w-round(32*scaleX)):
  for y in (round(64*scaleY),h-round(64*scaleY)):
   width=span(x,y,1,0,round(9*scaleX))
   height=span(x,y,0,1,round(9*scaleY))
   print('Reference',x,y,'size',width,height)
   assert abs(width-12*scaleX)<=2 and abs(height-12*scaleY)<=2 and mint(x,y)
 del raw
 print('PASS HiDPI UI, full native panel, all four edge markers aligned.')
finally:
 child.communicate('done\n',timeout=8)
