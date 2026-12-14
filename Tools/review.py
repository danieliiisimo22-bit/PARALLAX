"""Write a local, offline view of two instrumented runs next to Studio PNG exports."""
from pathlib import Path
import json
import sys
from statistics import median

def samples(path):
    result = []
    for line in Path(path).read_text().splitlines():
        if not line.startswith("PLX RX "):
            continue
        fields = line.split()
        def number(label):
            return float(fields[fields.index(label)+1]) if label in fields else None
        result.append([int(fields[2]),int(number('seq')),number('RTT'),number('≈'),int(number('valid'))])
    return result

a,b = [samples(p) for p in sys.argv[1:3]]
target = Path(sys.argv[3])
for name in ['01-rgb','02-depth','03-valid','04-cloud','05-fill','06-output']:
    assert (target/(name+'.png')).is_file()

page = """<!doctype html><html lang="es"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>PARALLAX · Revisión RGB-D</title>
<style>
*{box-sizing:border-box}body{margin:auto;max-width:1060px;padding:28px 5vw 80px;background:#101114;color:#f4f3ee;font:16px/1.55 system-ui}
small,button,th,td,output{font:13px ui-monospace,monospace}small{color:#fb965b;letter-spacing:1.6px}h1{font-size:clamp(28px,4vw,52px);letter-spacing:-.04em;line-height:1.05;margin:.4em 0}
h2{margin:44px 0 10px}p{color:#bcbfc5;max-width:78ch}button{background:#202227;color:white;border:1px solid #41444a;padding:10px;border-radius:6px;cursor:pointer}
button[aria-pressed=true]{background:#ff9354;color:#141414;border-color:#ff9354}
nav{display:flex;flex-wrap:wrap;gap:6px;margin:16px 0}
figure{width:100%;margin:0;position:relative;overflow:hidden}
img{width:100%;display:block}#after{position:absolute;inset:0;clip-path:inset(0 0 0 50%)}
#bar{position:absolute;top:0;bottom:0;width:2px;left:50%;background:white;pointer-events:none}
input{width:100%;accent-color:#ff9354}
table{width:100%;border-collapse:collapse}td,th{padding:12px 5px;text-align:right;border-bottom:1px solid #34363e}td:first-child,th:first-child{text-align:left}
th{color:#83d5ce}a,output{color:#ffaf7c}svg{width:100%;background:#181a20;display:block;margin:14px 0}
</style>
<small>PARALLAX  /  STUDIO</small>
<h1>Del color a Point Cloud</h1>
<p>IMAGESOURCE. Compara la imagen RGB de la izquierda con el pase elegido a la derecha. Arrastra el separador para inspeccionar el contorno y los huecos de profundidad.</p>
<nav id="passes"></nav>
<figure><img src="01-rgb.png" alt="RGB original"><img id="after" src="06-output.png" alt="Salida del grafo"><div id="bar"></div></figure>
<input id="split" type="range" min="0" max="100" value="50" aria-label="División antes y después">
<p>Los puntos azules en la vista Z + RGB muestran color de cámara donde falta profundidad. La vista Solo Z deja esos espacios vacíos.</p>
<a href="Comparacion.png">Ver las seis vistas juntas</a> · <a href="Preset.json">Preset del grafo</a>
<h2>Comparación de transmisiones</h2>
<table><thead><tr><th>Indicador</th><th>A</th><th>B</th></tr></thead><tbody id="results"></tbody></table>
<p>El editor mantuvo una mediana de 27,37 FPS con dos efectos. La mediana de envío a recepción mejoró, pero los picos y los descartes aumentaron. La medida excluye el sensor, el codificador y la presentación física.</p>
<h2>¿Cuándo se perdieron pares?</h2>
<p>Las barras representan huecos en los números de secuencia de cada tramo. Los contadores incluyen descartes de las aplicaciones. Usa el control para consultar cada muestra.</p>
<svg viewBox="0 0 800 145" id="plot" aria-label="Pares faltantes entre muestras del ensayo B"></svg>
<input type="range" id="sample" min="1" value="1" aria-label="Muestra del ensayo"><output id="detail"></output>
<script>
const $=s=>document.getElementById(s),runs=DATAHERE, actual=runs[1];
const names=['Profundidad','Validez','Solo Z · 10 mil','Z + RGB · 10 mil','Salida'];
['02-depth','03-valid','04-cloud','05-fill','06-output'].forEach((name,i)=>{
const btn=document.createElement('button');btn.textContent=names[i];btn.setAttribute('aria-pressed',i===4);
btn.onclick=()=>{for(const el of $('passes').children)el.setAttribute('aria-pressed',el===btn);
$('after').src=name+'.png';$('after').alt=names[i]};$('passes').append(btn)});
$('split').oninput=e=>{$('bar').style.left=e.target.value+'%';$('after').style.clipPath='inset(0 0 0 '+e.target.value+'%)'};
const fmt=(n,k=2)=>n.toFixed(k).replace('.',',');
const percentile=(r,i,p)=>{const a=r.map(v=>v[i]).filter(v=>v!==null).sort((a,b)=>a-b);
return p===.5?(a[Math.floor((a.length-1)/2)]+a[Math.floor(a.length/2)])/2:a[Math.ceil(a.length*p)-1]};
for(const [name,fn] of [['Pares / secuencia',r=>r.at(-1).slice(0,2).join(' / ')],['Faltantes',r=>fmt(100*(1-r.at(-1)[0]/r.at(-1)[1]))+' %'],['RTT mediano',r=>fmt(percentile(r,2,.5))+' ms'],['Envío → recepción · mediana',r=>fmt(percentile(r,3,.5))+' ms'],['Envío → recepción · p95',r=>fmt(percentile(r,3,.95))+' ms']]){
let row=$('results').insertRow();[name,...runs.map(fn)].forEach(v=>row.insertCell().textContent=v)}
$('sample').max=actual.length-1;
function show(){const i=+$('sample').value;let html='';
for(let j=1;j<actual.length;j++){let holes=actual[j][1]-actual[j][0]-actual[j-1][1]+actual[j-1][0],h=2+holes*3;
html+='<rect x="'+(7+20*(j-1))+'" y="'+(137-h)+'" width="15" height="'+h+'" fill="'+(i===j?'#ff9354':'#77cec8')+'"/>'}
$('plot').innerHTML=html;
let [n,seq,rtt,tx,z]=actual[i];$('detail').textContent='Par '+n+'  ·  Secuencia '+seq+'  ·  Faltantes acumulados '+(seq-n)+'  ·  RTT '+fmt(rtt,1)+' ms  ·  Z válida '+fmt(100*z/57600,1)+' %'}
$('sample').oninput=show;show();
</script></html>"""
origin = "Figura sintética de Studio, fotograma 33" if target.name == "Simulacion" else "Fuente RGB-D"
(target/'Revision.html').write_text(page.replace('IMAGESOURCE',origin).replace('DATAHERE',json.dumps([a,b])))
