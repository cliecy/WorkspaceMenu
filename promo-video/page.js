// Opens the film headless, with every file served from disk (no web server, no network).
const {launch}=require('./browser'),path=require('path'),R=__dirname;
const map={'/site/':path.join(R,'../site/'),'/src/':R+'/src/','/noto/':R+'/node_modules/@fontsource/noto-sans-sc/files/','/jbm/':R+'/node_modules/@fontsource/jetbrains-mono/files/'};
exports.open=async(lang,fmt,b)=>{b=b||await launch();const [w,h]=fmt=='v'?[1080,1920]:[1920,1080];const p=await b.newPage({viewport:{width:w,height:h}});
p.on('pageerror',e=>{console.error('PAGE',e.message);process.exitCode=1});p.on('console',m=>console.log('>',m.text()));
await p.route('**/*',r=>{const u=new URL(r.request().url()).pathname;for(const k in map)if(u.startsWith(k))return r.fulfill({path:map[k]+u.slice(k.length)});console.error('missing',u);r.abort()});
await p.goto(`http://film/src/film.html?lang=${lang}&fmt=${fmt}`);await p.evaluate(()=>ready);return{b,p}};
