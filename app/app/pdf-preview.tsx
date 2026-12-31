import { useEffect,useRef,useState, type ReactNode } from 'react';
import type { PDFDocumentLoadingTask,PDFDocumentProxy,RenderTask } from 'pdfjs-dist';
import { ArrowLeft,ArrowRight,ZoomIn,ZoomOut } from 'lucide-react';

type Surface={page:number;canvas:HTMLCanvasElement;pdf:PDFDocumentProxy};
export function PDFPreview({bytes,markup}:{bytes:ArrayBuffer;markup?:(surface:Surface)=>ReactNode}) {
  const canvas=useRef<HTMLCanvasElement>(null);
  const [doc,show]=useState<PDFDocumentProxy>();
  const [page,select]=useState(1);
  const [zoom,enlarge]=useState(false);
  const [failed,fail]=useState(false);
  const [rendered,done]=useState(0);
  useEffect(()=>{
    let active=true,task:PDFDocumentLoadingTask|undefined;
    void (async()=>{
      const pdf=await import('pdfjs-dist');
      if(!active) return;
      pdf.GlobalWorkerOptions.workerSrc=new URL('pdfjs-dist/build/pdf.worker.min.mjs',import.meta.url).toString();
      task=pdf.getDocument({data:bytes.slice(0),useWorkerFetch:false,useSystemFonts:false,maxImageSize:5000000,verbosity:0});
      const file=await task.promise;
      if(active) show(file);
    })().catch(()=>{if(active) fail(true);});
    return ()=>{active=false;void task?.destroy();};
  },[bytes]);
  useEffect(()=>{
    if(!doc) return;
    let active=true,paint:RenderTask|undefined;
    void doc.getPage(page).then(async sheet=>{
      if(!active||!canvas.current) return;
      const size=sheet.getViewport({scale:1});
      const scale=Math.min(2,2400/Math.max(size.width,size.height));
      if(!Number.isFinite(scale)||scale<=0) throw Error();
      const viewport=sheet.getViewport({scale});
      const target=canvas.current;
      target.width=Math.ceil(viewport.width);
      target.height=Math.ceil(viewport.height);
      paint=sheet.render({canvas:target,viewport});
      await paint.promise;
      if(active) done(page);
    }).catch(()=>{if(active) fail(true);});
    return ()=>{active=false;paint?.cancel();};
  },[doc,page]);
  if(failed) return <p role="alert">This browser couldn’t show the PDF. Download the copy to inspect it in a reader.</p>;
  return <section className="print-view" aria-label="PDF preview">
    {doc&&<div className="sheet-pager">
      <button className="icon" disabled={page===1} onClick={()=>select(page-1)} aria-label="Previous PDF page"><ArrowLeft/></button>
      <span aria-live="polite">Page {page} of {doc.numPages}</span>
      <button className="icon" onClick={()=>enlarge(!zoom)} aria-label={zoom?'Fit PDF to width':'Enlarge PDF'}>{zoom?<ZoomOut/>:<ZoomIn/>}</button>
      <button className="icon" disabled={page>=doc.numPages} onClick={()=>select(page+1)} aria-label="Next PDF page"><ArrowRight/></button>
    </div>}
    {rendered!==page&&<p role="status">Preparing preview…</p>}
    <div className={zoom?'print-page enlarged':'print-page'} tabIndex={zoom?0:undefined}
      role="region" aria-label="Document page">
      <div className={markup?'marked-sheet':undefined}>
        <canvas ref={canvas} hidden={rendered!==page} aria-label={(markup?'Reference page ':'Submission page ')+page}/>
        {markup&&doc&&canvas.current&&rendered===page&&markup({page,canvas:canvas.current,pdf:doc})}
      </div>
    </div>
  </section>;
}
