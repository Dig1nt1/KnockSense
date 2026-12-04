const fs=require('fs');const {chromium}=require('playwright');
const lock=fs.readFileSync('logo/knocksense-horizontal-reversed.svg').toString('base64');
(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1200,height:630}});
await p.setContent(`<html><body style="margin:0;width:1200px;height:630px;background:#0E1116;font-family:Inter,sans-serif;position:relative;overflow:hidden">
<div style="position:absolute;inset:0;background-image:linear-gradient(to right,rgba(255,255,255,.05) 1px,transparent 1px),linear-gradient(to bottom,rgba(255,255,255,.05) 1px,transparent 1px);background-size:100px 30px"></div>
<div style="position:absolute;left:96px;top:150px"><img src="data:image/svg+xml;base64,${lock}" style="height:150px"></div>
<div style="position:absolute;left:104px;top:345px;color:#fff;font-size:54px;font-weight:600;letter-spacing:-1.5px;line-height:1.15">Knock on your Mac.<br><span style="color:#8b93a7">It does the rest.</span></div>
<div style="position:absolute;left:106px;bottom:52px;color:#8b93a7;font-size:22px">Free for macOS · <span style="color:#4C8DFF">●&#8202;●</span> knock knock</div>
</body></html>`);await p.waitForTimeout(400);await p.screenshot({path:'social/og.png'});await b.close();})();
