import json, subprocess, time
from pathlib import Path
root=Path(__file__).resolve().parents[2]
exe=root/'.build/release/edge-speak'
out=root/'artifacts/validation-2026-12-15/latency-release.json'
para='这是一个用于测试长文本朗读延迟的段落。我们关注从启动命令到听到第一句话的时间，而不是等到整篇文章合成完毕。系统应当一边接收音频，一边播放，并在读完之后才退出。'
long=(para*30)[:1600]
results=[]
cases=[('zh-default-1','你好，这是语音朗读延迟测试。',[],False),('zh-default-2','你好，这是语音朗读延迟测试。',[],False),('en-default','Hello. This is a streaming speech latency test.',['--voice','en-US-JennyNeural'],False),('zh-short-fast',long[:30],['--rate=+100%'],False),('zh-medium-fast',long[:240],['--rate=+100%'],True),('zh-long-fast',long,['--rate=+100%'],True)]
for label,text,args,piped in cases:
 print('START '+json.dumps({'case':label,'characters':len(text),'utf8Bytes':len(text.encode()),'rate':args,'piped':piped},ensure_ascii=False),flush=True)
 start=time.monotonic()
 try:
  p=subprocess.run([str(exe),'--metrics',*args,*([] if piped else [text])],input=text if piped else None,text=True,capture_output=True,timeout=600)
  end=time.monotonic()
  row={'case':label,'characters':len(text),'utf8Bytes':len(text.encode()),'args':args,'stdin':piped,'exitCode':p.returncode,'wallSeconds':end-start,'stderr':p.stderr}
  if p.returncode==0:
   m=json.loads(p.stderr);row['metrics']=m
   if m.get('firstSignalHostSeconds') is not None:row['launchToFirstSignalSeconds']=m['firstSignalHostSeconds']-start
 except subprocess.TimeoutExpired as e:row={'case':label,'error':'timeout','seconds':time.monotonic()-start}
 results.append(row);out.write_text(json.dumps(results,ensure_ascii=False,indent=2))
 print('DONE '+json.dumps(row,ensure_ascii=False),flush=True)
