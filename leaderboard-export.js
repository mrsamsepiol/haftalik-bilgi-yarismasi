'use strict';
// Draw the same bounded leaderboard already returned to the signed-in user.
window.LeaderboardExport = (() => {
  const W=1240, ROW=78, TOP=250, BOTTOM=100, PER_PAGE=16;
  const esc = s => String(s ?? '');
  function fit(ctx, text, max) {
    text=esc(text).replace(/[\r\n\t]+/g,' ');
    if(ctx.measureText(text).width<=max)return text;
    while(text.length && ctx.measureText(text+'…').width>max)text=text.slice(0,-1);
    return text+'…';
  }
  function canvasFor(title, rows, first, totalPages=1, page=1, fixedHeight=0) {
    const c=document.createElement('canvas'); c.width=W; c.height=fixedHeight || TOP+Math.max(rows.length,1)*ROW+BOTTOM;
    const x=c.getContext('2d');
    x.fillStyle='#f8fafc';x.fillRect(0,0,c.width,c.height);
    x.fillStyle='#17243a';x.fillRect(0,0,W,14);
    x.fillStyle='#416fc4';x.font='bold 22px Arial';x.fillText('BİLGİ ARENASI  /  YARIŞMA SONUÇLARI',64,70);
    x.fillStyle='#17243a';x.font='bold 44px Arial';x.fillText(fit(x,title,1100),64,132);
    x.fillStyle='#66758b';x.font='26px Arial';x.fillText('Lider tablosu · Puan sırasına göre',64,180);
    x.fillStyle='#dbe3ef';x.fillRect(64,207,1112,2);
    if(!rows.length){x.fillStyle='#66758b';x.font='26px Arial';x.fillText('Katılımcı bulunmuyor.',64,TOP+45)}
    rows.forEach((r,i)=>{
      let y=TOP+i*ROW;
      if(i%2===0){x.fillStyle='#edf2f9';x.fillRect(52,y-18,1136,ROW)}
      x.fillStyle='#416fc4';x.font='bold 27px Arial';x.fillText(String(first+i+1).padStart(2,'0'),72,y+28);
      x.fillStyle='#17243a';x.font='bold 27px Arial';x.fillText(fit(x,r.username,540),150,y+19);
      x.fillStyle='#66758b';x.font='21px Arial';x.fillText(fit(x,r.class_name||'',540),150,y+47);
      x.textAlign='right';x.fillStyle='#17243a';x.font='bold 26px Arial';x.fillText(`${r.score} / ${r.total} puan`,1154,y+30);x.textAlign='left';
    });
    x.fillStyle='#66758b';x.font='20px Arial';x.fillText(totalPages>1?`Sayfa ${page} / ${totalPages}`:'Bilgi Arenası',64,c.height-34);
    return c;
  }
  const blobOf = (canvas,type,quality) => new Promise((resolve,reject)=>canvas.toBlob(b=>b?resolve(b):reject(Error('Görsel oluşturulamadı.')),type,quality));
  async function image(title,rows){return blobOf(canvasFor(title,rows,0),'image/png')}
  async function pdf(title,rows){
    const groups=[];for(let i=0;i<rows.length;i+=PER_PAGE)groups.push(rows.slice(i,i+PER_PAGE));if(!groups.length)groups.push([]);
    const images=await Promise.all(groups.map(async(g,i)=>{let c=canvasFor(title,g,i*PER_PAGE,groups.length,i+1,1754);return {w:c.width,h:c.height,data:new Uint8Array(await (await blobOf(c,'image/jpeg',0.92)).arrayBuffer())}}));
    // A self-contained, image-based PDF; JPEG streams keep Turkish text intact.
    const enc=new TextEncoder(),parts=[],offsets=[0];let len=0;
    function add(v){let a=typeof v==='string'?enc.encode(v):v;parts.push(a);len+=a.length}
    function obj(id,contents){offsets[id]=len;add(`${id} 0 obj\n`);contents();add('\nendobj\n')}
    add('%PDF-1.4\n%binary\n');
    obj(1,()=>add('<< /Type /Catalog /Pages 2 0 R >>'));
    obj(2,()=>add(`<< /Type /Pages /Kids [${images.map((_,i)=>`${3+i*3} 0 R`).join(' ')}] /Count ${images.length} >>`));
    images.forEach((im,i)=>{let p=3+i*3,img=p+1,content=p+2;let height=(595*im.h/im.w).toFixed(2);
      obj(p,()=>add(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 ${height}] /Resources << /XObject << /Im0 ${img} 0 R >> >> /Contents ${content} 0 R >>`));
      obj(img,()=>{add(`<< /Type /XObject /Subtype /Image /Width ${im.w} /Height ${im.h} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${im.data.length} >>\nstream\n`);add(im.data);add('\nendstream')});
      let stream=`q 595 0 0 ${height} 0 0 cm /Im0 Do Q\n`;obj(content,()=>add(`<< /Length ${enc.encode(stream).length} >>\nstream\n${stream}endstream`));
    });
    const start=len;add(`xref\n0 ${offsets.length}\n0000000000 65535 f \n`);for(let i=1;i<offsets.length;i++)add(`${String(offsets[i]).padStart(10,'0')} 00000 n \n`);
    add(`trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\nstartxref\n${start}\n%%EOF`);
    return new Blob(parts,{type:'application/pdf'});
  }
  function save(blob,name){const url=URL.createObjectURL(blob),a=document.createElement('a');a.href=url;a.download=name;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),60000)}
  async function deliver(title,rows,format,share){
    const blob=await (format==='pdf'?pdf(title,rows):image(title,rows));
    const name='lider-tablosu.'+(format==='pdf'?'pdf':'png');
    if(share && typeof File!=='undefined' && navigator.share){let file=new File([blob],name,{type:blob.type});if(navigator.canShare?.({files:[file]})){try{await navigator.share({files:[file],title:esc(title)+' · Lider tablosu'});return 'shared'}catch(e){if(e.name==='AbortError')return 'cancelled'}}}
    save(blob,name);return share?'downloaded-fallback':'downloaded';
  }
  return {image,pdf,deliver};
})();
