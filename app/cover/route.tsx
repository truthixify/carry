import { ImageResponse } from 'next/og';
export const dynamic='force-static';

export function GET() {
  return new ImageResponse(<div style={{height:630,width:1200,padding:'78px 88px',background:'#f9f7eb',color:'#163c31',
    display:'flex',alignItems:'center',justifyContent:'space-between'}}>
    <div style={{display:'flex',flexDirection:'column',width:634}}>
      <div style={{display:'flex',alignItems:'center',fontSize:47,fontWeight:700,letterSpacing:-2}}>
        <svg width="58" height="58" viewBox="0 0 34 34" fill="none">
          <path fill="#225640" d="M1 10 17 2l16 8-16 8Z"/>
          <path stroke="#225640" strokeWidth="3.2" strokeLinecap="round" strokeLinejoin="round" d="m3 17 14 7 14-7M3 24l14 7 14-7"/>
        </svg><span style={{marginLeft:15}}>Carry</span>
      </div>
      <div style={{fontSize:88,letterSpacing:-5,lineHeight:1.04,marginTop:102}}>Pick up where you left off.</div>
    </div>
    <div style={{display:'flex',position:'relative',height:426,width:349,background:'#225640',borderRadius:25,transform:'rotate(8deg)'}}>
      <div style={{display:'flex',flexDirection:'column',position:'absolute',top:24,right:27,height:400,width:322,
        border:'1px solid #d4cdb3',borderRadius:12,background:'#fffdf4',padding:36,transform:'rotate(-15deg)'}}>
        <div style={{fontSize:19,letterSpacing:4}}>FIELD NOTES</div>
        <div style={{display:'flex',height:132,background:'#d2e0cd',margin:'28px 0',borderRadius:7,overflow:'hidden'}}>
          <svg viewBox="0 0 250 132" width="250" height="132">
            <circle cx="170" cy="46" r="25" fill="#df9056"/>
            <path d="M0 41 L135 100 L250 59 V132 H0Z" fill="#829c73"/>
            <path d="M0 121 L160 89 L250 75 V132 H0Z" fill="#255748"/>
          </svg>
        </div>
        {[1,2,3,4].map(i=><span key={i} style={{width:i===4?140:250,height:3,background:i===2?'#d6a344':'#b9c7b6',marginBottom:23}}/>)}
      </div>
    </div>
  </div>,{width:1200,height:630});
}
