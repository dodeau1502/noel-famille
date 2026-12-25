/* Soirée du 24 : téléphone des joueurs et télécommande de l'administrateur (chargé à la demande par index.html, comme fete.js).
   Script classique : il partage les variables globales de la page (token, api, esc, faces, toast, typing, paint, home…) et ne fait RIEN au chargement
   sauf définir ses fonctions. Tout nom global commence par « soi ». L'état vient de la base (noel_soiree_state / noel_soiree_admin_view), lu par
   sondage ; le téléphone ne décide de rien : il suit la télé. Règle 1 : aucun écran de liste ou de cadeau ici. */
let soiR = null, soiV = null, soiAdm = null, soiTab = "jouer", soiAT = "tele", soiLoop = 0, soiBusy = false, soiOffline = false, soiOff = 0;
let soiSent = {}, soiTxt = "", soiMis = null, soiCar = null, soiSkew = 0, soiGroups = null, soiMsg = "", soiPrep = null, soiReactAfter = null;
const SOI_EMO = ["👏", "😂", "🔥", "😮", "🎄"];
const SOI_CSS = `
.soi-on body{background-image:none!important}.soi-on body::before,.soi-on body::after,.soi-on #app::before,.soi-on #app::after{display:none!important}
.soi{min-height:100vh;background:#102019;color:#fbf4e4;font-family:Figtree,system-ui,sans-serif;padding:14px 14px 96px;font-size:18px}
html[data-simple] .soi{font-size:22px}
.soi h1{font-family:Fraunces,Georgia,serif;font-size:1.5em;margin:6px 0 10px;line-height:1.15}
.soi h2{font-size:.8em;letter-spacing:.08em;text-transform:uppercase;color:#f2c765;margin:18px 0 6px}
.soi p{margin:6px 0}
.soi .muted{opacity:.7}
.soi .card{background:#182d24;border:1px solid #2d4a3d;border-radius:18px;padding:14px;margin:10px 0}
.soi .head{display:flex;align-items:center;gap:10px;background:#182d24;border-radius:16px;padding:10px 14px;margin-bottom:8px}
.soi .head b{font-size:1.25em;color:#f2c765}
.soi button,.soi .btn{min-height:56px;border:0;border-radius:16px;background:#2f9e6a;color:#fff;font:inherit;font-weight:700;padding:10px 16px;touch-action:manipulation}
html[data-simple] .soi button{min-height:64px}
.soi button.alt{background:#2d4a3d}.soi button.red{background:#c0392b}.soi button.gold{background:#f2c765;color:#24180a}
.soi button:disabled{opacity:.45}
.soi .tiles{display:grid;gap:10px}
.soi .tiles button{text-align:left;font-size:1.05em;background:#21402f;border:2px solid #3a6a52;min-height:72px}
.soi .tiles button.me{border-color:#f2c765;background:#2a5a3f}
.soi .vote{display:grid;grid-template-columns:1fr 1fr;gap:10px}
.soi .vote button{display:flex;flex-direction:column;align-items:center;justify-content:center;min-height:112px;padding:10px 6px;background:#21402f;border:3px solid #3a6a52}
.soi .vote button i{font-style:normal;font-size:2em;line-height:1.2}.soi .vote button span{font-weight:800;min-height:1.3em}
.soi .vote button.on{background:#f2b531;border-color:#f2b531;color:#17131f}
.soi .mates{text-align:center}
.soi .people{display:grid;grid-template-columns:repeat(3,1fr);gap:8px}
.soi .people button{display:flex;flex-direction:column;align-items:center;gap:4px;min-height:92px;background:#21402f;border:2px solid #3a6a52;padding:8px 4px;font-size:.85em}
.soi .av{width:46px;height:46px;border-radius:50%;background:#2d4a3d center/cover;display:grid;place-items:center;font-weight:700}
.soi input[type=text],.soi textarea{width:100%;box-sizing:border-box;min-height:56px;border-radius:14px;border:2px solid #3a6a52;background:#0b1712;color:#fbf4e4;font:inherit;padding:8px 12px}
.soi .sug{display:flex;flex-wrap:wrap;gap:6px;margin:8px 0}.soi .sug button{min-height:44px;font-weight:500;background:#21402f}
.soi .bar{position:fixed;left:0;right:0;bottom:0;display:grid;grid-template-columns:repeat(4,minmax(0,1fr));background:#0b1712;border-top:2px solid #2d4a3d;padding:6px 6px calc(6px + env(safe-area-inset-bottom));z-index:5}
.soi .bar button{background:none;min-height:60px;font-size:.78em;font-weight:600;display:flex;flex-direction:column;gap:2px;align-items:center;color:#cfd8cf}
.soi .bar button.on{color:#f2c765}
.soi .react{display:flex;gap:8px;justify-content:space-between;margin-top:14px}.soi .react button{flex:1;font-size:1.7em;background:#21402f;padding:6px}
.soi .head{flex-wrap:wrap}.soi .head>span:not(.teamchip){white-space:nowrap}.soi .teamchip{flex:0 0 100%;font-weight:800;white-space:nowrap;border-top:2px dashed rgba(255,255,255,.25);padding-top:6px;margin-top:2px}
.soi .teamrank{margin:6px 0 14px}.soi .teamrank .em{font-size:1.5em}
.soi[data-g=rem] .top .row button{white-space:nowrap}.soi .prow{align-items:center}.soi .prow.bad{background:rgba(232,65,44,.14);border-radius:12px}.soi .dot{align-self:center;display:inline-block;width:14px;min-width:14px;max-width:14px;height:14px;flex:0 0 14px;border-radius:50%;background:#8a8a8a;border:2px solid #17131f}.soi .dot.on{background:#3dcf7a}
.soi .chip{display:inline-flex;align-items:center;gap:6px;padding:4px 8px;border-radius:999px;background:rgba(255,255,255,.12)}.soi .chip button{min-height:32px;padding:2px 8px}
.soi .rank{display:flex;align-items:center;gap:10px;padding:8px 10px;border-radius:12px;margin:4px 0;background:#182d24}
.soi .rank.me{outline:2px solid #f2c765}.soi .rank .n{width:2em;font-weight:800;color:#f2c765}.soi .rank .s{margin-left:auto;font-weight:800}
.soi .mis{position:relative;filter:blur(14px);transition:filter .2s;user-select:none;-webkit-user-select:none;font-size:1.15em;line-height:1.35}
.soi .mis.hold{filter:none}
.soi .big{font-size:2.4em;text-align:center;margin:18px 0;font-family:Fraunces,Georgia,serif}
.soi .cd{font-variant-numeric:tabular-nums;font-weight:800;color:#f2c765}
.soi .dot{align-self:center;display:inline-block;width:34px;height:34px;border-radius:50%;border:3px solid #fff;vertical-align:middle}
.soi .off{background:#7a2b22;border-radius:10px;padding:6px 10px;font-size:.8em;margin-bottom:8px}
.soi .rem .top{position:sticky;top:0;background:#102019;padding:6px 0;z-index:4;border-bottom:1px solid #2d4a3d}
.soi .row{display:flex;gap:8px;align-items:center;margin:6px 0;flex-wrap:wrap}.soi .row>span{flex:1;min-width:120px}
.soi .row button{min-height:48px;padding:6px 12px}
.soi .bars i{display:block;height:14px;background:#2f9e6a;border-radius:7px;min-width:4px}
/* ---- Joueur : papier découpé, mêmes couleurs que la télé ---- */
.soi[data-g]{--bg:#0f5c45;--bg2:#0c4d3a;--pop:#f2b531;--ink:#17131f;--paper:#f6ecd6;--fg:#f6ecd6;--sh:3px 3px 0 var(--ink);color:var(--fg);font-weight:600;
  position:relative;isolation:isolate;background:none}
.soi[data-g]::before{content:"";position:fixed;top:0;left:0;right:0;bottom:0;z-index:-1;background-color:var(--bg);background-image:repeating-conic-gradient(from 0deg at 50% 30%,var(--bg) 0 7.5deg,var(--bg2) 7.5deg 15deg)}
.soi[data-g=blind]{--bg:#2540d8;--bg2:#1d33b8;--pop:#ffd23f}
.soi[data-g=demi]{--bg:#e8412c;--bg2:#d03520;--pop:#ffe08a}
.soi[data-g=stars]{--bg:#ff8fb1;--bg2:#f9799f;--pop:#fff0a8;--fg:#17131f;--sh:none}
.soi[data-g=qdlf]{--bg:#ff9a2e;--bg2:#f08a1c;--pop:#fff0a8;--fg:#17131f;--sh:none}
.soi[data-g=proche]{--bg:#0b7f7b;--bg2:#096e6a;--pop:#ffe15c}
.soi[data-g=paroles]{--bg:#c91f63;--bg2:#b01855;--pop:#ffe15c}
.soi[data-g] .pws{display:flex;flex-wrap:wrap;margin:10px -3px}.soi[data-g] .pws span{min-width:44px;min-height:42px;margin:3px;padding:5px 9px;background:rgba(255,255,255,.22);border:3px solid var(--ink);border-radius:10px;font-weight:800;line-height:1.25;text-align:center;overflow-wrap:anywhere}
.soi[data-g] .pws span.on{background:var(--pop);color:var(--ink)}.soi[data-g] .pws span.more{background:var(--ink);color:var(--paper)}.soi[data-g] .card .pws span{background:#e9dcc0}.soi[data-g] .card .pws span.on{background:var(--pop)}.soi[data-g] .bef{font-size:1.15em;margin:6px 0}
.soi[data-g=pareil]{--bg:#7b3fe4;--bg2:#6a2fd0;--pop:#ffd23f}
.soi[data-g=reveal]{--bg:#1b1a24;--bg2:#14131b;--pop:#ff4d3d}
.soi[data-g=w]{--bg:#7b3fe4;--bg2:#6a2fd0;--pop:#ffd23f}
.soi[data-g] h1{font-family:Fraunces,Georgia,serif;font-weight:600;font-size:1.9em;line-height:1.02;letter-spacing:-.01em;margin:8px 0 14px;color:var(--fg);text-shadow:var(--sh)}
.soi[data-g] h2{display:inline-block;background:var(--pop);color:var(--ink);border:3px solid var(--ink);border-radius:10px;padding:2px 12px;font-size:.78em;letter-spacing:.04em;margin:14px 0 8px;transform:rotate(-1.5deg)}
.soi[data-g] .muted{opacity:1;font-weight:700;color:var(--fg)}
.soi[data-g] ::placeholder{color:#6b6275;opacity:1}
.soi[data-g] p>button{width:100%}
.soi[data-g] .card{background:var(--paper);color:var(--ink);border:4px solid var(--ink);border-radius:22px;box-shadow:6px 6px 0 var(--ink);padding:16px}
.soi[data-g] .card .muted,.soi[data-g] .card small{color:var(--ink);opacity:.7}
.soi[data-g] .head{background:var(--ink);color:var(--paper);border:0;border-radius:18px;box-shadow:5px 5px 0 rgba(0,0,0,.28)}
.soi[data-g] .head small{color:var(--paper)}
.soi[data-g] button,.soi[data-g] .btn{background:var(--pop);color:var(--ink);border:4px solid var(--ink);border-radius:18px;box-shadow:5px 5px 0 var(--ink);font-weight:800;transition:transform .08s,box-shadow .08s}
.soi[data-g] button:active{transform:translate(4px,4px);box-shadow:1px 1px 0 var(--ink)}
.soi[data-g] button.alt{background:var(--paper)}
.soi[data-g] button.red{background:#e8412c;color:#fff}
.soi[data-g] button:disabled{opacity:.5}
.soi[data-g] .tiles{gap:14px}
.soi[data-g] .tiles button{background:var(--paper);border:5px solid var(--ink);border-radius:22px;min-height:84px;font-size:1.25em;font-weight:800;line-height:1.1;display:flex;align-items:center;gap:14px;padding:10px 16px}
.soi[data-g] .tiles button i{flex:none;width:54px;height:54px;border-radius:50%;background:var(--c);color:#fff;border:4px solid var(--ink);display:grid;place-items:center;font-style:normal;font-size:1.1em}
.soi[data-g] .people{gap:12px}
.soi[data-g] .people button{background:var(--paper);border:4px solid var(--ink);min-height:104px;font-size:.95em;font-weight:800;padding:8px 4px}
.soi[data-g] .av{background-color:var(--paper);color:var(--ink);border:3px solid var(--ink)}
.soi[data-g] .sug button{min-height:48px;background:var(--paper)}
.soi[data-g] input[type=text],.soi[data-g] textarea{background:var(--paper);color:var(--ink);border:4px solid var(--ink);border-radius:18px;font-weight:700}
.soi[data-g] .rank{background:var(--paper);color:var(--ink);border:4px solid var(--ink);border-radius:16px;box-shadow:4px 4px 0 var(--ink);outline:0;padding:8px 12px;margin:10px 0}
.soi[data-g] .card>button.alt{box-shadow:none;border-width:3px}
.soi[data-g] .rank{font-size:1.2em;font-weight:800}
.soi[data-g] .rank.me{background:var(--pop)}
.soi .cens{display:inline-block;height:1em;border-radius:4px;background:currentColor;vertical-align:middle}.soi .hid .av{background:var(--ink,#111);color:var(--paper,#fff)}
.soi .hid .rank{animation:soihid 4.8s ease-in-out infinite}.soi .hid .rank:nth-child(2n){animation-name:soihid2}.soi .hid .rank:nth-child(4n+3),.soi .hid .rank:nth-child(4n+4){animation-delay:-1.7s}.soi .hid .rank:last-child:nth-child(odd){animation:none}
@keyframes soihid{0%,30%,100%{transform:none}50%,80%{transform:translateY(calc(100% + 10px))}}@keyframes soihid2{0%,30%,100%{transform:none}50%,80%{transform:translateY(calc(-100% - 10px))}}
@media (prefers-reduced-motion:reduce){.soi .hid .rank{animation:none!important}}
.soi[data-g] .rank .n{color:var(--ink);font-family:Fraunces,Georgia,serif;font-size:1.3em}
.soi[data-g] .bar{background:var(--ink);border-top:0;padding-top:8px}
.soi[data-g] .bar button{background:none;border:0;box-shadow:none;color:var(--paper);font-size:.9em;min-height:56px;padding:4px 2px;justify-content:center}@media (max-width:400px){.soi[data-g] .bar button{font-size:14px;letter-spacing:-.02em}}
.soi[data-g] .bar button.on{color:var(--ink);background:var(--pop);border-radius:14px}
.soi[data-g] .react button{flex:none;width:15vw;height:15vw;max-width:66px;max-height:66px;background:var(--paper);border-radius:50%;min-height:0;padding:0;font-size:1.6em}
.soi[data-g] .big{font-family:Fraunces,Georgia,serif;font-weight:600;font-size:2.6em;line-height:1;margin:10px 0}
.soi[data-g] .cdp{display:inline-block;background:var(--ink);color:var(--pop);border-radius:30px;padding:2px 18px;font-weight:800;font-size:1.3em;margin:0 0 12px}
.soi[data-g] .cdp .cd{color:var(--pop)}
.soi[data-g] .found{display:flex;gap:12px;margin:14px 0}
.soi[data-g] .found span{flex:1;text-align:center;font-weight:800;font-size:1.15em;padding:10px;border:4px dashed rgba(255,255,255,.5);border-radius:16px;color:var(--fg)}
.soi[data-g] .found span.on{background:#1f9d6b;border:4px solid var(--ink);color:#fff;box-shadow:4px 4px 0 var(--ink)}
.soi .row:empty{display:none}.soi[data-g] .nrow{display:flex;align-items:center;gap:12px}.soi[data-g] .nrow input{flex:1;min-width:0;font-size:1.9em;font-weight:800;text-align:center;padding:10px}.soi[data-g] .nrow b{flex:none;font-size:1.2em;color:var(--fg);text-shadow:var(--sh)}
.soi[data-g] .bmsg{min-height:1.5em;font-weight:800;font-size:1.1em;color:var(--pop);word-wrap:break-word;overflow-wrap:anywhere;margin:8px 0}
.soi[data-g] .drow{display:flex;gap:12px;align-items:center}.soi[data-g] .drow .cdp{margin:0}
.soi[data-g] .dpts{background:var(--pop);color:var(--ink);border:3px solid var(--ink);border-radius:10px;padding:2px 12px;font-weight:800;transform:rotate(-2deg)}
.soi[data-g] .dcs{display:grid;grid-template-columns:repeat(6,1fr);gap:7px;margin:14px 0 4px}
.soi[data-g] .dcs span{display:flex;flex-direction:column;align-items:center;gap:3px}
.soi[data-g] .dcs i{display:grid;place-items:center;width:100%;height:46px;box-sizing:border-box;border:3px solid rgba(23,19,31,.33);border-radius:12px;background:rgba(255,255,255,.15);font-style:normal;font-weight:800;font-size:1.35em;color:#fff}
.soi[data-g] .dcs small{font-weight:800;font-size:.8em;color:var(--fg);text-shadow:2px 2px 0 var(--ink)}
.soi[data-g] .dcs .cur i{border:4px dashed var(--pop)}.soi[data-g] .dcs .t i{background:#1f9d6b;border-color:var(--ink)}.soi[data-g] .dcs .a i{background:#ffb400;border-color:var(--ink);color:var(--ink)}
.soi[data-g] .dcs .x i{background:var(--ink);border-color:var(--ink)}.soi[data-g] .dcs .p i{background:#cfc8d6;border-color:var(--ink);color:var(--ink)}
.soi[data-g] .duo{display:grid;grid-template-columns:1fr 1.5fr;gap:12px;margin-top:12px}
.soi[data-g] .sug{display:grid;gap:10px;margin:12px 0 0}.soi[data-g] .sug button{text-align:left;font-size:1.05em;font-weight:800;line-height:1.2;box-shadow:3px 3px 0 var(--ink);border-width:3px;border-radius:12px;padding:8px 14px;min-height:54px;word-wrap:break-word;overflow-wrap:anywhere;touch-action:manipulation}.soi[data-g] .sug small{display:block;font-size:.8em;font-weight:600;opacity:.75}.soi[data-g] .sug .art{background:var(--pop)}.soi[data-g] .sug .raw{background:none;border-style:dashed;border-color:currentColor;color:var(--fg);box-shadow:none}.soi[data-g] .sug:empty{display:none}
.soi #soitxt.find{scroll-margin-top:14px}.soi-typ .soi{padding-bottom:70vh}.soi-typ .soi .bar{display:none}.soi .sug .bmsg{display:none}.soi-typ .soi .sug .bmsg{display:block;font-size:1.3em;text-align:center}.soi[data-g] .pass{margin-top:16px}
.soi[data-g] h1.q{font-size:1.6em}.soi[data-g] .drow [data-z]{flex:1;min-width:0;text-align:right}.soi[data-g] .pad{display:grid;grid-template-columns:repeat(3,1fr);gap:9px;margin:12px 0}.soi[data-g] .pad button{min-height:50px;padding:0;font-size:1.6em;font-weight:800;background:var(--paper);color:var(--ink);box-shadow:3px 3px 0 var(--ink);touch-action:manipulation;user-select:none;-webkit-user-select:none}
@media (max-height:740px){.soi[data-g] .people{gap:10px}.soi[data-g] .people button{min-height:84px;padding:5px 3px;font-size:.85em;line-height:1.1;justify-content:center}.soi[data-g] .people .av{width:36px;height:36px}.soi[data-g] h1.q{font-size:1.4em}.soi[data-g] .nrow input{padding:4px}.soi[data-g] .pad button{min-height:46px}}@media (min-height:800px){.soi[data-g] .pad button{min-height:58px}}
.soi[data-g] .chs{display:grid;grid-template-columns:1fr 1fr;gap:12px;margin:12px 0}.soi[data-g] .chs button{min-height:62px;padding:8px 10px;font-size:1.05em;font-weight:800;line-height:1.15;background:var(--paper);color:var(--ink);word-wrap:break-word;overflow-wrap:anywhere;touch-action:manipulation}.soi[data-g] .chs .on{background:var(--pop)}.soi[data-g] .chs button:last-child:nth-child(odd){grid-column:1/-1}.soi[data-g] .chs .oth{background:none;border-style:dashed;border-color:currentColor;color:var(--fg);box-shadow:none}
.soi[data-g] .sent{display:flex;align-items:center;gap:16px;margin:16px 0}
.soi[data-g] .sent i{flex:none;width:76px;height:76px;border-radius:50%;background:#1f9d6b;color:#fff;border:5px solid var(--ink);box-shadow:5px 5px 0 var(--ink);display:grid;place-items:center;font-style:normal;font-size:2.4em;font-weight:800}
.soi[data-g] .sent b{font-size:1.5em;color:var(--fg);text-shadow:var(--sh)}
.soi[data-g] .wait{margin-top:12vh}
.soi[data-g] .wait .cap{font-weight:800;text-transform:uppercase;font-size:11vw;line-height:1;letter-spacing:-.03em;color:var(--paper);text-shadow:5px 5px 0 var(--ink)}
@media (min-width:540px){.soi[data-g] .wait .cap{font-size:3.3em}}
.soi[data-g] .wait .tag{display:inline-block;margin-top:18px;background:var(--pop);color:var(--ink);border:4px solid var(--ink);border-radius:12px;box-shadow:5px 5px 0 var(--ink);padding:4px 16px;font-weight:800;font-size:1.1em;transform:rotate(-2deg)}
.soi[data-g] .pts{display:inline-block;background:var(--pop);color:var(--ink);border:4px solid var(--ink);border-radius:14px;box-shadow:5px 5px 0 var(--ink);padding:4px 18px;font-weight:800;font-size:1.4em;transform:rotate(-2deg);margin:10px 0}
.soi[data-g] .mis{font-weight:700}
.soi.wrc{text-align:center;padding-top:22px}
.wrc .wcc{max-width:440px;margin:0 auto}
.wrc .wcard{--q:calc((100vw - 28px) / 640);background:#f6ecd6;color:#17131f;border:calc(8*var(--q)) solid #17131f;border-radius:calc(44*var(--q));box-shadow:calc(14*var(--q)) calc(14*var(--q)) 0 #17131f;overflow:hidden;text-align:left;font-family:Figtree,system-ui,sans-serif}
.wrc .wcard .khd{background:var(--cbg);color:#f6ecd6;padding:calc(26*var(--q)) calc(34*var(--q)) calc(22*var(--q));display:flex;align-items:center;gap:calc(26*var(--q));border-bottom:calc(8*var(--q)) solid #17131f;position:relative;overflow:hidden}
.wrc .wcard .khd::after{content:"";position:absolute;right:calc(-150*var(--q));top:calc(-150*var(--q));width:calc(260*var(--q));height:calc(260*var(--q));border-radius:50%;background:var(--cpop);opacity:.9}
.wrc .wcard .kav{flex:none;width:calc(150*var(--q));height:calc(150*var(--q));border-radius:50%;background:#f6ecd6 center/cover no-repeat;border:calc(7*var(--q)) solid #17131f;box-shadow:calc(10*var(--q)) calc(10*var(--q)) 0 #17131f;display:grid;place-items:center;font-weight:800;font-size:calc(70*var(--q));color:#17131f;z-index:1}
.wrc .wcard .kwho{z-index:1;min-width:0}
.wrc .wcard .kyr{font-weight:800;font-size:calc(28*var(--q));letter-spacing:.08em;text-transform:uppercase;color:var(--cpop);white-space:nowrap}
.wrc .wcard .knm{font-weight:800;font-size:calc(68*var(--q));line-height:.92;text-transform:uppercase;letter-spacing:-.02em;text-shadow:calc(5*var(--q)) calc(5*var(--q)) 0 #17131f;word-wrap:break-word;overflow-wrap:anywhere}
.wrc .wcard .ktro{display:flex;align-items:center;gap:calc(22*var(--q));padding:calc(20*var(--q)) calc(34*var(--q));background:var(--cpop);border-bottom:calc(8*var(--q)) solid #17131f}
.wrc .wcard .ktro .ke{font-size:calc(92*var(--q));line-height:1;flex:none}
.wrc .wcard .ktro b{display:block;font-size:calc(50*var(--q));line-height:1;text-transform:uppercase;font-weight:800}
.wrc .wcard .ktro small{display:block;font-size:calc(32*var(--q));font-weight:700;margin-top:calc(6*var(--q));line-height:1.1}
.wrc .wcard .kst{padding:calc(8*var(--q)) calc(34*var(--q)) calc(12*var(--q))}
.wrc .wcard .ksr{display:flex;align-items:center;gap:calc(20*var(--q));padding:calc(15*var(--q)) 0;border-bottom:calc(4*var(--q)) dashed rgba(23,19,31,.28)}
.wrc .wcard .ksr:last-child{border:0}
.wrc .wcard .ksr b{font-family:Fraunces,Georgia,serif;font-weight:600;font-size:calc(88*var(--q));line-height:.9;min-width:calc(190*var(--q));flex:none}
.wrc .wcard .ksr span{font-weight:800;font-size:calc(34*var(--q));line-height:1.05;text-transform:uppercase;flex:1;min-width:0;display:flex;flex-direction:column;align-items:flex-start;gap:calc(10*var(--q))}
.wrc .wcard .ksr em{font-style:normal;text-transform:none;background:#17131f;color:#f6ecd6;border-radius:999px;font-weight:800;font-size:calc(30*var(--q));padding:calc(6*var(--q)) calc(18*var(--q));white-space:nowrap}
.wrc .wcard .ksr em.one{background:#c42a14}
.wrc .wcard .kmore{padding:calc(14*var(--q)) calc(34*var(--q)) calc(20*var(--q));border-top:calc(8*var(--q)) solid #17131f;font-weight:700;font-size:calc(30*var(--q));line-height:1.25;background:#fff7e3}
.wrc .wcard .kmore p{margin:calc(4*var(--q)) 0}
.wrc .wcard .kft{background:#17131f;color:#f6ecd6;padding:calc(16*var(--q)) calc(34*var(--q));font-weight:800;font-size:calc(28*var(--q));letter-spacing:.14em;text-transform:uppercase;display:flex;justify-content:space-between;gap:calc(14*var(--q))}
.wrc .wcard .kft i{font-style:normal;color:var(--cpop)}
@media (min-width:468px){.wrc .wcard{--q:.6875px}}
.wrc .acts{margin-top:22px}
.soi .mis{cursor:pointer}
.soi .card label.cnl{display:flex;flex-direction:row;align-items:center;justify-content:flex-start;margin:0 0 8px;text-align:left}.soi .cnl .av{margin-right:10px}
.soi .card textarea{font-size:max(16px,1em);resize:vertical;line-height:1.35;padding:10px 12px}
.soi .cns{display:block;min-height:1.3em;margin-top:4px}
/* Question ouverte : seulement la question (ni score, ni menu) */
.soi.ask{padding-bottom:28px}
#soioff{position:fixed;left:0;right:0;top:0;z-index:9;background:#e8412c;color:#fff;text-align:center;font:700 16px/1.3 Figtree,system-ui,sans-serif;padding:8px 12px;pointer-events:none}
/* Vieux téléphones : pas d'espace automatique entre les blocs alignés (Safari avant 14.1, Chrome avant 84) */
.nogap .soi .head>*+*,.nogap .soi .rank>*+*,.nogap .soi .row>*+*,.nogap .soi .chip>*+*{margin-left:10px}
.nogap .soi .tiles button>*+*,.nogap .soi .found>*+*,.nogap .soi .nrow>*+*,.nogap .soi .drow>*+*,.nogap .soi .sent>*+*{margin-left:14px}
.nogap .soi [data-soi^="cpl:"]>*+*{margin-left:10px}.nogap .soi .head>.teamchip{margin-left:0}.nogap .soi .rank>.s{margin-left:auto;padding-left:8px}.nogap .soi .vote button{margin-bottom:10px}.nogap .soi .people button>*+*,.nogap .soi .dcs span>*+*{margin-top:4px}
.nogap .wrc .khd>*+*,.nogap .wrc .ktro>*+*,.nogap .wrc .ksr>*+*{margin-left:calc(22*var(--q))}.nogap .wrc .ksr span>*+*{margin-top:calc(8*var(--q))}
/* Téléphone peu puissant : aplats, sans rayons ni animation */
.lent .soi[data-g]::before{background-image:none}.lent .soi *{transition:none!important}
/* ---- Télécommande : même style, plus serré ---- */
.soi[data-g=rem]{--bg:#2a2536;--bg2:#221e2d;--pop:#f2b531;--fg:#f6ecd6;--sh:3px 3px 0 var(--ink);padding-top:10px}
.soi[data-g] .people button.on{background:var(--pop);outline:6px solid var(--ink);outline-offset:-2px}
.soi[data-g=rem] h1{font-size:1.5em;margin:4px 0 8px}
.soi[data-g] h2::before{display:none}
.soi[data-g=rem] .top{position:sticky;top:0;z-index:4;background:var(--ink);margin:0 -14px 10px;padding:10px 14px;border-radius:22px;box-shadow:0 6px 0 rgba(0,0,0,.25)}
.soi[data-g=rem] .top p,.soi[data-g=rem] .top .row span{color:var(--paper);font-weight:700}
.soi[data-g=rem] .top .cd{color:var(--pop)}
.soi[data-g=rem] button{background:#1f9d6b;color:#fff;border-width:3px;border-radius:14px;box-shadow:3px 3px 0 var(--ink);min-height:50px;font-size:.95em}
.soi[data-g=rem] button:active{transform:translate(2px,2px);box-shadow:1px 1px 0 var(--ink)}
.soi[data-g=rem] button.alt{background:var(--paper);color:var(--ink)}
.soi[data-g=rem] button.gold{background:var(--pop);color:var(--ink)}
.soi[data-g=rem] button.red{background:#e8412c;color:#fff}
.soi[data-g=rem] button.next{flex:1;min-height:64px;font-size:1.25em;background:var(--pop);color:var(--ink);box-shadow:5px 5px 0 #000}
.soi[data-g=rem] .top .row{gap:8px;flex-wrap:nowrap}.soi[data-g=rem] .top .row>span{min-width:0;font-size:1.05em;line-height:1.15}.soi[data-g=rem] .top .row button:not(.next){min-height:44px;padding:2px 4px;flex:1;min-width:0;font-size:.85em}
.soi[data-g=rem] .top .row button:not(.next){box-shadow:none;border-color:var(--paper);background:transparent;color:var(--paper)}
.soi[data-g=rem] .top .row button.gold{background:var(--pop);color:var(--ink);border-color:var(--ink)}
.soi[data-g=rem] .row{background:var(--paper);color:var(--ink);border:3px solid var(--ink);border-radius:14px;padding:8px 10px;box-shadow:3px 3px 0 var(--ink);margin:10px 0}
.soi[data-g=rem] .top .row{background:none;border:0;box-shadow:none;color:var(--paper);padding:0;margin:6px 0}
.soi[data-g=rem] .row .muted,.soi[data-g=rem] .row small{color:var(--ink)}
.soi[data-g=rem] .row>span{min-width:80px}
.soi[data-g=rem] .row button:not(.next){padding:2px 6px;min-width:40px;min-height:44px;font-size:.88em;border-radius:12px}
.soi[data-g=rem] .card{padding:12px}
.soi[data-g=rem] .card .row{box-shadow:none;border-width:2px;background:#fff8e8}
.soi[data-g=rem] .card b{color:var(--ink)}
.soi[data-g=rem] select{min-height:50px;border:3px solid var(--ink);border-radius:12px;background:var(--paper);color:var(--ink);font-weight:700}
.soi.rem{padding-bottom:110px;padding-top:0}@media (min-width:600px){.soi.rem{max-width:600px;margin:0 auto}}
.soi.rem .sol{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:var(--pop)!important}
.soi.rem .rt .wide{grid-column:span 2}
.soi.rem .tv{display:flex;align-items:center;color:var(--paper)}.soi.rem .tv>i{font-style:normal;font-size:1.9em;line-height:1;margin-right:12px}.soi.rem .tv>span{flex:1;min-width:0}.soi.rem .tv b{display:block;font-size:1.25em;line-height:1.15}.soi.rem .tv small{display:block;font-size:.8em;font-weight:600;color:#cfc6b4}
.soi.rem .tv>.cd{flex:0 0 auto;font-size:1.7em;font-weight:800;color:var(--pop);margin-left:10px;font-variant-numeric:tabular-nums}
.soi[data-g=rem] .top button.next{display:block;width:100%;margin:10px 0 4px;line-height:1.15}.soi[data-g=rem] .top button.go,.soi[data-g=rem] button.go{opacity:.6}
.soi[data-g=rem] .top .row button:not(.next){min-height:46px;font-size:.9em;white-space:normal;line-height:1.1;padding:4px 8px}.soi[data-g=rem] .top .sm button:not(.next){border-color:transparent;min-height:44px;color:#cfc6b4;white-space:nowrap;padding:4px 0;font-size:.86em}
.soi[data-g=rem] .top p{margin:6px 0 0}.soi.rem .now{font-size:1.1em}
.soi.rem .rt{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));grid-gap:10px;gap:10px}
.soi[data-g=rem] .rt button{background:var(--paper);color:var(--ink);min-height:80px;padding:6px 2px;text-align:center;font-size:.86em;line-height:1.12}
.soi.rem .rt i{display:block;font-style:normal;font-size:1.75em;line-height:1.15;margin-bottom:3px}.soi.rem .rt b{display:block;font-weight:800;color:inherit}.soi.rem .rt small{display:block;font-size:.8em;font-weight:600;opacity:.75;margin-top:2px}
.soi[data-g=rem] .rt button.on{background:var(--pop);box-shadow:0 0 0 3px var(--paper)}.soi[data-g=rem] .rt button:disabled{opacity:.5}
.soi[data-g=rem] button.arm{background:#e8412c!important;color:#fff!important}
.soi.rem .acts{display:flex;flex-wrap:wrap;margin:6px -4px}.soi[data-g=rem] .acts button{flex:1 1 auto;margin:4px;min-height:50px;padding:6px 12px}.soi[data-g=rem] .acts.two button{flex:1 1 42%}
.soi[data-g=rem] button.fold{display:block;width:100%;margin:8px 0}
.soi[data-g=rem] button.prow2{display:flex;align-items:center;width:100%;text-align:left;margin:8px 0;padding:8px 12px}.soi.rem .prow2>span{flex:1;min-width:0;margin-left:12px;line-height:1.2}.soi.rem .prow2 small{font-weight:600;opacity:.75}.soi.rem .prow2 .pt{font-size:1.3em;margin-left:8px}.soi.rem .gone{opacity:.55}
.soi[data-g=rem] .prow2 .dot{display:block;flex:0 0 18px;width:18px;min-width:18px;max-width:18px;height:18px;min-height:0;align-self:center;padding:0;margin:0}
.soi[data-g=rem] .bar{background:var(--ink)}.soi[data-g=rem] .bar button{background:none;border:0;box-shadow:none;color:#cfc6b4;font-size:.8em;min-height:58px;padding:4px 2px}.soi[data-g=rem] .bar i{font-style:normal;font-size:1.45em;line-height:1.1}.soi[data-g=rem] .bar button.on{background:var(--pop);color:var(--ink);border-radius:14px}
.soi[data-g=rem] select{width:100%}
.soi[data-g=rem] .off{background:#e8412c;color:#fff;border-radius:12px;font-weight:700}
@media (prefers-reduced-motion:reduce){.soi *{transition:none!important;animation:none!important}}
.soi[data-g] .vote button{background:#f6ecd6;color:#17131f}
.soi[data-g] .vote button.on{background:var(--pop);outline:5px solid #fff;outline-offset:-1px}
.soi[data-g] .vote button.on b::before{content:"✓ "}
`;
const soiNow = () => Date.now() + soiSkew;
const soiPeople = () => (soiR && soiR.board || []).flatMap(p => (p.members || []).map((id, i) => ({id, name: (p.names || [])[i] || p.label, player: p.player}))).concat(((soiR && soiR.state || {}).game || {}).extra || []);   // extra : l'animateur, à « Qui dans la famille »
// Photo de profil : « faces » donne le numéro de la photo (servie à /photo/<numéro>.jpg) ; sans photo, l'initiale
const soiAv = (id, name) => { const u = String((faces && faces[String(id)]) || ""), ok = /^[a-f0-9]{24}$/.test(u); return `<span class="av"${ok ? ` style="background-image:url('/photo/${u}.jpg')"` : ""}>${ok ? "" : esc((name || "?").slice(0, 1))}</span>`; };
let soiFaAt = Date.now();
function soiFaces(){   // relu chaque minute : une photo ajoutée pendant la soirée apparaît chez tous
  if(Date.now() - soiFaAt < 60000 || document.hidden) return; soiFaAt = Date.now();
  api("noel_faces").then(f => { if(f && f.faces) faces = f.faces; }).catch(() => {});
}
// Envoyer sans jamais perdre un toucher : si le réseau coupe, on recommence tout seul (la base ignore une réponse déjà reçue)
const soiWait = ms => new Promise(ok => setTimeout(ok, ms));
async function soiSend(fn, args){
  for(let n = 0; ; n++) try{ return await api(fn, args); }catch(e){ if(!e || !e.net || n >= 5) throw e; soiOff = 2; soiOffShow(true); await soiWait([500, 1000, 2000, 3000, 3000][n]); }
}
function soiOffShow(on){   // bandeau à part : l'écran n'est pas redessiné, le clavier reste ouvert
  soiOffline = on; let b = document.getElementById("soioff");
  if(on && !b){ b = document.createElement("div"); b.id = "soioff"; b.setAttribute("role", "status"); b.textContent = "Pas de réseau, je réessaie tout seul…"; document.body.appendChild(b); }
  else if(!on && b) b.remove();
}
const soiErr = e => toast(e && e.message || "Ça n'a pas marché.");

/* ---------- Boucle de lecture ---------- */
function soiStart(){
  if(!document.getElementById("soicss")){ const s = document.createElement("style"); s.id = "soicss"; s.textContent = SOI_CSS; document.head.append(s); soiOld(); }
  if(soiLoop) return;
  soiLoop = -1; soiPoll();   // -1 : « en marche » ; jamais 1, qui serait le numéro du minuteur de quelqu'un d'autre
  if(soiStart.on) return; soiStart.on = true;   // les écouteurs une seule fois, même si la soirée est quittée puis rouverte
  const wake = () => { if(!document.hidden && soiLoop) soiPoll(); };   // retour de veille, réseau revenu : on relit tout de suite
  document.addEventListener("visibilitychange", wake); ["online", "focus", "pageshow"].forEach(k => window.addEventListener(k, wake));
  app.addEventListener("click", soiClick); app.addEventListener("input", soiInput);
  app.addEventListener("keydown", e => { if(e.key !== "Enter" || e.isComposing || e.target.id !== "soitxt") return; e.preventDefault();
    if(document.querySelector(".soi .sug")){ const B = document.querySelectorAll(".soi .sug button"); if(B.length === 1) B[0].click(); else if(B.length) toast("Touche ta réponse dans la liste."); return; }
    const b = document.querySelector('[data-soi="asend"],[data-soi^="send:"]'); if(b) b.click(); });
  app.addEventListener("mousedown", e => { if(e.target.closest(".soi .sug button")) e.preventDefault(); });   // le clavier reste ouvert
  app.addEventListener("focusin", e => { if(e.target.id !== "soitxt" || !document.querySelector(".soi .sug")) return; document.documentElement.classList.add("soi-typ");
    setTimeout(() => { if(document.activeElement === e.target) try{ e.target.scrollIntoView({block: "start", behavior: "smooth"}); }catch(x){ e.target.scrollIntoView(); } }, 250); });   // la liste passe au-dessus du clavier
  app.addEventListener("focusout", e => { setTimeout(soiTyp, 60); if(e.target.dataset.soin){ soiNtSave(+e.target.dataset.soin); setTimeout(soiRender, 80); } });
  document.addEventListener("visibilitychange", () => { if(document.hidden) soiNtFlush(); });
  // Un doigt posé : l'écran n'est pas redessiné sous lui, sinon le toucher serait perdu
  const down = () => { soiDown = Date.now(); }, up = () => { soiDown = 0; if(soiLate) setTimeout(() => { if(soiLate && !soiDown) soiRender(); }, 350); };
  ["touchstart", "mousedown"].forEach(k => app.addEventListener(k, down, {passive: true, capture: true})); ["touchend", "touchcancel", "mouseup"].forEach(k => document.addEventListener(k, up, {passive: true, capture: true}));
  setInterval(soiTick, 250);
}
let soiDown = 0, soiLate = false, soiGen = 0, soiAt = 0, soiBad = 0;
function soiTyp(){ const a = document.activeElement, on = !!(a && a.id === "soitxt" && document.querySelector(".soi .sug")); document.documentElement.classList.toggle("soi-typ", on); }
function soiOld(){   // ce que ce téléphone ne sait pas faire
  const H = document.documentElement.classList, d = document.createElement("div"); d.style.cssText = "display:flex;flex-direction:column;row-gap:1px;position:absolute;visibility:hidden";
  d.appendChild(document.createElement("div")); d.appendChild(document.createElement("div")); document.body.appendChild(d); if(d.scrollHeight !== 1) H.add("nogap"); d.remove();
  if((navigator.deviceMemory && navigator.deviceMemory <= 2) || (navigator.hardwareConcurrency && navigator.hardwareConcurrency <= 2)) H.add("lent");
}
function soiStop(){ clearTimeout(soiLoop); soiGen++; soiLoop = 0; soiR = soiAdm = soiMis = soiCar = null; soiNt = {}; soiV = null; soiOffShow(false); }
async function soiPoll(){   // une seule lecture compte à la fois : une nouvelle rend la précédente caduque (elle peut être restée bloquée pendant la veille)
  clearTimeout(soiLoop); const gen = ++soiGen; soiAt = Date.now(); soiLoop = soiLoop || -1;
  if(!token){ soiLoop = 0; return; }
  const admin = !!(soiR && soiR.admin) || !!(home && home.me && home.me.admin);
  try{
    if(!document.hidden || !soiR){   // la première lecture part toujours, même si le téléphone se croit en veille
      const calls = [api("noel_soiree_state", {p_v: soiV, p_react_after: soiReactAfter})];
      if(admin && soiTab !== "none") calls.push(api("noel_soiree_admin_view").catch(() => null));
      const [r, adm] = await Promise.all(calls); if(gen !== soiGen) return;
      soiOff = 0; if(soiOffline) soiOffShow(false);
      if(adm && adm.ok) soiAdm = adm;
      if(!r.same){ soiR = r; soiV = r.v; if(r.server_now) soiSkew = Date.parse(r.server_now) - Date.now(); }
      const ph = soiR && soiR.phase;
      if(!soi && ph && ph !== "off") soi = {phase: ph, group: soiR.group, player: !!soiR.me, teaser_at: soiR.teaser_at};
      if(soi && ph && ph !== soi.phase){ soi.phase = ph; if(!(soi.player && ph === "soiree") && !soiRoute()){ soiLoop = 0; render(); return; } }
      soiRender(); soiFaces();
    }
  }catch(e){
    if(gen !== soiGen) return;
    if(e && e.code === "session"){ soiLoop = 0; soiOffShow(false); return; }
    soiOff++; if(soiOff >= 2 && !soiOffline) soiOffShow(true);
  }
  soiLoop = setTimeout(soiPoll, soiOff ? 1500 : admin ? 800 : 1000);
}
const soiRoute = () => /^soiree/.test(route());
const soiAdmin = () => !!(home && home.me && home.me.admin) || !!(soiR && soiR.admin) || !!(soiAdm);

/* ---------- Rendu ---------- */

// ---- Wrapped : ma carte perso (noel_wrapped_me) ----
let soiWrMe = null, soiWrAsk = false;
function soiWrapCard(){
  if(!soiWrMe && !soiWrAsk){ soiWrAsk = true;
    const got = r => { soiWrMe = r; if(r && r.error === "wait") setTimeout(() => { soiWrMe = null; soiWrAsk = false; soiDraw.last = null; soiRender(); }, 8000); soiDraw.last = null; soiRender(); };
    api("noel_wrapped_me").then(got).catch(e => got({error: (e && e.code) || "net"})); }
  const m = soiWrMe;
  if(!m) return `<div class="soi" data-g="w"><div class="wait"><div class="cap">Un instant</div></div></div>`;
  if(m.error === "wait") return `<div class="soi" data-g="w"><div class="wait"><div class="cap">Regarde<br>la télé</div><span class="tag">Ta carte arrive après</span></div></div>`;
  if(m.error) return `<div class="soi" data-g="w"><div class="wait"><div class="cap">Bientôt</div><span class="tag">Ta carte n'est pas prête</span></div><p><button class="alt" data-soi="back">Revenir aux listes</button></p></div>`;
  const CK = {ideas: ["idées ajoutées", "i"], loved: ["réactions reçues", "i"], given: ["réactions données", "i"], mods: ["modifications", "i"], sum: ["de souhaits", "e"], mins: ["sur le site", "h"], visits: ["visites", "i"]};
  const fmt = (t, n) => t === "e" ? Math.round(n).toLocaleString("fr-FR").replace(/[\u202f\u00a0]/g, "\u00a0") + "\u00a0€" : t === "h" ? (n >= 60 ? Math.floor(n / 60) + "\u00a0h" + (n % 60 ? "\u00a0" + String(Math.round(n % 60)).padStart(2, "0") : "") : Math.round(n) + "\u00a0min") : String(Math.round(n));
  const mine = (m.mine || []).filter(x => CK[x.key]);
  const order = Object.keys(CK);
  const best = mine.slice().sort((a, b) => ((a.rank - 1) / Math.max(1, a.of - 1)) - ((b.rank - 1) / Math.max(1, b.of - 1)) || order.indexOf(a.key) - order.indexOf(b.key)).slice(0, 3);
  const cols = [["#0f5c45", "#f2b531"], ["#2540d8", "#ffd23f"], ["#b3389c", "#ffd9f4"], ["#0b7f7b", "#fff0a8"], ["#7b3fe4", "#ffd23f"], ["#c4560a", "#fff0a8"], ["#e8412c", "#ffe08a"], ["#1c1f4a", "#ffd23f"]];
  const [bg, pop] = cols[(m.name || "").length % cols.length];
  const tr = m.trophy, ord = n => n === 1 ? "1er" : n + "e";
  const nm = String(m.name || "").replace(/[♪✩˚✧⋆]/gu, "").trim() || m.name;
  const av = m.photo ? `<i class="av" style="background-image:url(&quot;/photo/${esc(m.photo)}.jpg&quot;)"></i>` : `<i class="av">${esc(Array.from(nm)[0] || "?")}</i>`;
  const more = [
    m.player && m.rank ? `<p>🎮 ${ord(m.rank)} à la soirée · ${esc(m.score)} points</p>` : "",
    m.title ? `<p>${esc(m.title.emoji)} ${esc(m.title.title)}</p>` : "",
    m.song ? `<p>🎵 Ta chanson de naissance (${esc(m.song.year)}) : ${esc(m.song.title)}, ${esc(m.song.artist)}</p>` : "",
    m.gifters && m.gifters.length ? `<p>🎁 ${m.gifters.map(esc).join(", ")} ${m.gifters.length > 1 ? "t'ont" : "t'a"} gâté.</p>` : ""].join("");
  return `<div class="soi wrc" data-g="w"><div class="wcc"><div class="wcard" style="--cbg:${bg};--cpop:${pop}"><div class="khd">${av}<div class="kwho"><div class="kyr">Wrapped · Noël ${new Date().getFullYear()}</div><div class="knm">${esc(nm)}</div></div></div>
    ${tr ? `<div class="ktro"><div class="ke">${esc(tr.emoji)}</div><div><b>${esc(tr.title)}</b><small>${esc(tr.fact)}</small></div></div>` : ""}
    <div class="kst">${best.map(b => { const c = CK[b.key]; return `<div class="ksr"><b>${esc(fmt(c[1], b.n))}</b><span>${esc(c[0])}${b.of >= 3 ? `<em class="${b.rank === 1 ? "one" : ""}">${b.rank === 1 ? "N°1 🏆" : ord(b.rank) + " sur " + b.of}</em>` : ""}</span></div>`; }).join("")}</div>
    ${more ? `<div class="kmore">${more}</div>` : ""}
    <div class="kft"><span>La famille</span><i>✦ Joyeux Noël ✦</i></div></div></div>
    <div class="acts"><p><button data-soi="share">Partager ma carte</button></p><p><button class="alt" data-soi="back">Revenir aux listes</button></p></div></div>`;
}
async function soiWrapShare(){
  const m = soiWrMe; if(!m || m.error) return;
  const txt = `Mon Noël en famille${m.trophy ? " : " + m.trophy.emoji + " " + m.trophy.title : ""} · ${m.ideas} idées${m.rank ? `, ${m.rank}${m.rank === 1 ? "er" : "e"} à la soirée` : ""}${m.title ? `, ${m.title.title}` : ""} 🎄`;
  try{ if(navigator.share) await navigator.share({text: txt}); else { await navigator.clipboard.writeText(txt); toast("Texte copié"); } }catch(e){}
}
// Une erreur d'affichage n'arrête jamais la soirée : on redessine au tour suivant ; si ça insiste, la page se recharge seule (une fois par minute au plus)
function soiRender(){
  if(soiDown && Date.now() - soiDown < 1500){ soiLate = true; return; }
  soiLate = false;
  try{ soiDraw(); soiBad = 0; }catch(e){ console.error(e); soiDraw.last = null;
    if(++soiBad >= 4) try{ if(Date.now() - +(sessionStorage.getItem("soirl") || 0) > 60000){ sessionStorage.setItem("soirl", Date.now()); location.reload(); } }catch(x){} }
}
function soiDraw(){
  soiStart();
  if(!soiR && !soiAdm) return paint(`<div class="soi" data-g="podium"><h1>La soirée</h1><p class="muted">Un instant…</p></div>`);
  const qz = soiR && soiR.state && soiR.state.screen === "wrapped" && soiR.state.quiz;
  if(qz && !qz.closed && soiQzKey !== qz.key){ soiQzKey = qz.key; if((qz.n || 0) === 0) delete soiQz[qz.key]; soiTab = "jouer"; }   // une question arrive : on la montre, quel que soit l'onglet ouvert
  const wrapOnly = soiR && !qz && !soiAdmin() && (soiR.phase === "wrapped" || (soiR.phase === "off" && soiR.wrapped));
  const html = wrapOnly ? soiWrapCard() : soiAdmin() && (soiRoute() || !(soi && soi.player)) ? soiRemote() : soiPlayer();
  // Le texte en cours de frappe ne fait pas partie de l'écran : sinon chaque relecture redessinait tout et fermait le clavier
  const flat = html.replace(/ data-v="\d+"/, "").replace(/(id="soitxt"[^>]*?) value="[^"]*"/, "$1").replace(/(<div class="sug"[^>]*>)[\s\S]*?<\/div>/, "$1</div>"), Z = /<!--z-->([\s\S]*?)<!--\/z-->/, key = flat.replace(Z, "");
  // On écrit dans le carnet : l'écran attend (les textes s'enregistrent à part) ; une question qui arrive passe quand même devant
  if(document.activeElement && document.activeElement.dataset.soin && html.includes(`id="${document.activeElement.id}"`)) return;
  const fld = document.getElementById("soitxt");
  if(typing() || fld){   // un champ à l'écran : on ne redessine que ce qui change
    if(soiDraw.last === flat) return;
    const z = document.querySelector("[data-z]");
    if(z && fld && Z.test(html) && soiDraw.key === key){ z.innerHTML = Z.exec(html)[1]; soiDraw.last = flat; soiSug(); return; }
  }
  const had = fld && document.activeElement === fld;
  soiDraw.last = flat; soiDraw.key = key;
  paint(html.replace("<!--z-->", "<div data-z>").replace("<!--/z-->", "</div>"));
  if(had){ const f = document.getElementById("soitxt"); if(f){ f.focus({preventScroll: true}); f.setSelectionRange(f.value.length, f.value.length); } }
  if(fld && !document.getElementById("soitxt")) window.scrollTo(0, 0);
  soiSug(); soiAfterPaint();
}
function soiBar(){
  const t = (k, l) => `<button class="${soiTab === k ? "on" : ""}" data-soi="tab:${k}">${l}</button>`;
  return `<nav class="bar" aria-label="Soirée">${t("jouer", "Jouer")}${t("mission", "Mission")}${t("carnet", "Carnet")}${t("classement", "Classement")}</nav>`;
}
// Classement censuré par l'animateur : la base n'envoie plus aucun vrai score. Au podium, le téléphone attend que la télé ait montré les gagnants.
let soiHidWas = false, soiHidT = 0;
function soiHid(){
  const st = (soiR && soiR.state) || {};
  if(st.hide && st.screen !== "podium"){ soiHidWas = true; return true; }
  if(soiHidWas){ soiHidWas = false; if(st.screen === "podium"){ soiHidT = Date.now() + 7000; setTimeout(soiRender, 7060); } }
  return Date.now() < soiHidT;
}
function soiHead(){
  let me = soiR && soiR.me; if(!me) return "";
  if(soiHid()) return `<div class="head"><b>🤫</b><span>Score secret<br><small class="muted">Rendez-vous au podium</small></span>${me.team ? `<span class="teamchip">${esc(me.team.emoji)} ${esc(me.team.name)}</span>` : ""}</div>`;
  { const g = soiR.state && soiR.state.screen === "game" && soiR.state.game;   // mon score ne bouge pas avant la fin de la révélation à la télé
    if(g && /^(proche|pareil|paroles)$/.test(g.kind)){ if(g.step === "main") soiAskMe = me; else if(soiAskMe && soiAk.item === g.item && (!soiAk.seen || Date.now() < soiAk.seen)) me = soiAskMe; } }
  const fl = me.flame >= 2 ? ` · série ${me.flame}` : "";
  const gap = !me.score ? "Bonne chance !" : me.rank === 1 ? "Tu mènes !" : me.gap != null ? `à ${me.gap} point${me.gap > 1 ? "s" : ""} de ${esc(me.ahead)}` : "";
  const tm = me.team ? `<span class="teamchip">${esc(me.team.emoji)} ${esc(me.team.name)}</span>` : "";
  return `<div class="head"><b>${!me.score ? "🎄" : me.rank + (me.rank === 1 ? "er" : "e")}</b><span>${me.score} pts${fl}<br><small class="muted">${gap}</small></span>${me.boost ? `<span title="Remontée">Remontée +50 %</span>` : ""}${tm}</div>`;
}
function soiPlayer(){
  const g = soiR && soiR.state && soiR.state.screen === "game" && soiR.state.game, ask = soiAsking(g), vt = soiR && soiR.state && soiR.state.screen === "vote" && soiR.state.vote, k = ask ? g.item + ":" + g.step.replace(/^p\d$/, "p") : vt && !vt.closed ? "vote" : "";
  if(k !== soiAskK && !(document.activeElement && document.activeElement.id === "soinote")){ soiAskK = k; if(k) soiTab = "jouer"; }   // une question arrive : on la montre, quel que soit l'onglet ouvert
  const only = ask && soiTab === "jouer", body = soiTab === "mission" ? soiMission() : soiTab === "carnet" ? soiCarnet() : soiTab === "classement" ? soiRanking() : soiPlay();
  const back = soiR && soiR.phase !== "soiree" ? `<p><button class="alt" data-soi="back">← Revenir aux listes</button></p>` : "";
  const st = (soiR && soiR.state) || {}, th = st.screen === "game" && st.game ? st.game.kind : st.screen === "reveal" ? "reveal" : "podium";
  return `<div class="soi${only ? " ask" : ""}" data-g="${th}" data-v="${soiV}">${only ? (soiHead(), "") : soiHead()}${body}${back}${soiR && soiR.phase === "soiree" && !only ? soiBar() : ""}</div>`;
}
let soiAskK = "";
const soiAsking = g => !!(g && !g.closed && /^(main|bonus|p\d)$/.test(g.step));
function soiReact(){ return `<div class="react">${SOI_EMO.map(e => `<button data-soi="react:${e}" aria-label="Réagir ${e}">${e}</button>`).join("")}</div>`; }
function soiNext(st){
  const n = (st.program || []).find(p => st.screen === "transition" && st.next ? p.key === st.next : !p.done && !p.skipped);
  return n && !(st.screen === "attente" && /^(fin|noir)$/.test((st.wait || {}).k)) ? `<p class="muted">Ensuite : <b>${esc(n.title)}</b>${n.at ? " · " + esc(n.at) : ""}</p>` : "";
}
function soiVoteView(st){
  const v = st.vote, mine = v.mine, C = v.counts || {};
  if(v.closed){ const w = SOI_JX[v.winner] || ["🎲", v.winner]; return `<div class="wait"><div class="cap">${w[0]} ${esc(w[1])}</div><span class="tag">Le jeu choisi !</span></div>${soiReact()}`; }
  return `<h1>On joue à quoi ?</h1><p class="muted">${mine ? "✓ C'est noté. Tu peux encore changer." : "Touche le jeu que tu veux."}</p><div class="vote">${(v.options || []).map(k => { const x = SOI_JX[k] || ["🎲", k], on = mine === k;
    return `<button class="${on ? "on" : ""}" aria-pressed="${on}" data-soi="vote:${k}"><i>${x[0]}</i><b>${esc(x[1])}</b><span>${C[k] || ""}</span></button>`; }).join("")}</div>`;
}
const soiMates = () => { const t = soiR && soiR.me && soiR.me.team, T = (((soiR && soiR.state) || {}).teams || {}).list; if(!t || !T || !T[t.idx]) return "";
  const n = (T[t.idx].players || []).filter(id => id !== soiR.me.player).map(id => ((soiR.board || []).find(p => p.player === id) || {}).label).filter(Boolean);
  return `<p class="mates">${esc(t.emoji)} Équipe <b>${esc(t.name)}</b>${n.length ? " · avec " + esc(n.join(", ")) : ""}</p>`; };
function soiPlay(){
  const st = (soiR && soiR.state) || {}, g = st.game;
  if(st.screen === "vote" && st.vote) return soiVoteView(st);
  if(st.screen === "game" && g) return soiGame(g, st);
  if(st.screen === "wrapped" && st.quiz) return soiQuiz(st.quiz);
  const msg = {antenne: ["Regarde la télé", "Ça va commencer"], repas: ["Bon appétit", "Les missions continuent"], transition: ["Prépare-toi", "Épreuve suivante"],
    classement: ["Classement", "Sur la télé"], reveal: ["Révélations", "Sur la télé"], podium: ["Podium", "Sur la télé"], wrapped: ["Wrapped", "Sur la télé"],
    attente: {debut: ["Ça va commencer", "Garde ton téléphone"], pause: ["Pause", (st.wait || {}).until ? "On reprend dans " : "On revient vite"], cadeaux: ["Bientôt minuit", "Regarde la télé"], fin: ["Merci !", "Joyeux Noël"]}[(st.wait || {}).k]}[st.screen] || ["La soirée", ""];
  return `<div class="wait"><div class="cap">${msg[0]}</div>${msg[1] ? `<span class="tag">${msg[1]}${st.screen === "attente" && st.wait.k === "pause" && st.wait.until ? `<span data-soims="${esc(st.wait.until)}"></span>` : ""}</span>` : ""}</div>${soiMates()}${soiNext(st)}${soiReact()}`;
}
// Question du Wrapped : on devine avant la télé ; la bonne réponse n'arrive ici qu'à la révélation
let soiQz = {}, soiQzKey = "";
function soiQuiz(q){
  const mine = soiQz[q.key], opts = q.options || [], nm = id => (opts.find(o => +o.id === +id) || {}).name || "", me = home && home.me && home.me.id;
  if(q.closed){ const ok = (q.found || []).map(Number).includes(+me); return `<h1>${esc((q.answer || []).map(nm).filter(Boolean).join(" et "))}</h1><div class="pts">${ok ? "Bien vu !" : mine ? "Raté" : "C'était la réponse"}</div>${soiReact()}`; }
  return `<h1>${esc(q.text)}</h1>${mine ? `<p class="muted">✓ ${esc(nm(mine))}. Tu peux encore changer.</p>` : ""}<div class="people">${opts.map(o => `<button class="${+mine === +o.id ? "on" : ""}" aria-pressed="${+mine === +o.id}" data-soi="qz:${o.id}">${soiAv(o.id, o.name)}${esc(o.name)}</button>`).join("")}</div>`;
}
const soiPts = g => g.my_points != null ? `<div class="pts">${g.my_points > 0 ? "+" + g.my_points + " points" : "Pas de point"}</div>` : "";
const soiSentBox = t => `<div class="sent"><i>✓</i><b>${t}</b></div>`;
function soiCd(g){ return g.deadline_at && !g.closed ? `<div class="cdp"><span class="cd" data-soicd="${esc(g.deadline_at)}"></span></div>` : ""; }
function soiPeopleGrid(act){ return `<div class="people">${soiPeople().map(p => `<button data-soi="${act}:${p.id}">${soiAv(p.id, p.name)}${esc(p.name)}</button>`).join("")}</div>`; }
// Blind test : ce que J'AI trouvé, et le résultat du dernier essai (zone mise à jour sur place, le clavier reste ouvert)
let soiBl = {item: 0, msg: "", busy: false};
function soiBlindZone(g){
  const m = g.mine || {}, all = m.title && m.artist, msg = soiBl.item === g.item ? soiBl.msg : "";
  if(all) return `<div class="found"><span class="on">✓ Titre</span><span class="on">✓ Artiste</span></div>${soiSentBox("Tout trouvé !")}`;
  return `<div class="found"><span class="${m.title ? "on" : ""}">${m.title ? "✓ " : ""}Titre</span><span class="${m.artist ? "on" : ""}">${m.artist ? "✓ " : ""}Artiste</span></div><p class="bmsg" role="status">${g.closed ? "C'est fini !" : esc(msg)}</p>`;
}
async function soiBlindSend(g, pick){
  const i = document.getElementById("soitxt"), t = (i && i.value || "").trim(); if(!t || soiBl.busy) return; if(i) i.focus();
  if(soiBl.item !== g.item) soiBl = {item: g.item, msg: "", busy: false}; soiBl.busy = true; soiBl.msg = "J'envoie…"; soiSay(soiBl.msg);
  try{
    const was = g.mine || {}, r = await soiSend("noel_soiree_answer", {p_item: g.item, p_step: "main", p_value: pick ? {text: t, pick} : {text: t}}), now = soiR && soiR.state && soiR.state.game;
    const nt = r.title && !was.title, na = r.artist && !was.artist;
    soiBl.msg = nt || na ? (nt ? "Titre trouvé ! Et l'artiste ?" : "Artiste trouvé ! Et le titre ?") : `« ${t} » : non, essaie encore`;
    if(now && now.item === g.item) now.mine = {title: r.title, artist: r.artist, text: t};
    soiTxt = ""; if(i && i.value.trim() === t) i.value = ""; else if(i) soiTxt = i.value; soiSug();
    if(navigator.vibrate) navigator.vibrate(nt || na ? [30, 40, 60] : 15);
  }catch(er){ soiBl.msg = ""; if(er.code !== "taken") soiErr(er); }
  soiBl.busy = false; soiSay(""); soiRender();
}
let soiTxI = 0;
function soiGame(g, st){
  if(soiTxI !== g.item){ soiTxI = g.item; if(g.kind === "blind" || g.kind === "demi"){ soiTxt = ""; const i = document.getElementById("soitxt"); if(i) i.value = ""; soiSug(); } }   // nouveau morceau : champ vide
  const key = g.item + ":" + g.step, sent = typeof soiSent[key] === "string" ? soiSent[key] : g.answered || soiSent[key], k = g.kind;
  let h = "";
  if(k === "blind"){
    if(g.step === "main"){
      soiDemiCat();
      const m = g.mine || {}, all = m.title && m.artist;
      h = `<h1>C'est quoi ?</h1>${soiCd(g)}<!--z-->${soiBlindZone(g)}<!--/z-->` + (all || g.closed ? "" :
soiSearch("Titre ou artiste"));
    }else if(g.step === "answer"){
      const s = g.solution || {}, m = g.mine || {};
      h = `<h1>C'était…</h1><div class="card"><p class="big" style="font-size:1.6em">${esc(s.title)}<br><small>${esc(s.artist)}</small></p></div>${m.title || m.artist ? `<p class="muted">✓ Tu as trouvé ${m.title && m.artist ? "le titre et l'artiste" : m.title ? "le titre" : "l'artiste"}</p>` : ""}${soiPts(g)}${soiReact()}`;
    }else if(g.step === "bonus"){
      h = `<h1>Qui est né cette année-là ?</h1>${soiCd(g)}` + (sent ? `${soiSentBox(typeof sent === "string" ? esc(sent) : "Envoyé")}` : soiPeopleGrid("ans:bonus"));
    }else{
      const s = g.solution || {}, nm = soiPeople().filter(p => (s.born || []).includes(p.id)).map(p => p.name);
      h = `<h1>${esc(nm.join(" et ") || "Personne")}</h1><p class="big" style="font-size:1.6em">${nm.length > 1 ? "Ils sont deux ! " : ""}${s.year ? "En " + esc(s.year) : ""}</p>${soiPts(g)}${soiReact()}`;
    }
  }else if(k === "demi"){
    const M = Object.values(g.mine || {}), won = M.some(m => m.title);
    if(/^p\d$/.test(g.step)){
      soiDemiCat();
      h = `<!--z-->${soiDemiZone(g)}<!--/z-->` + (won ? "" :
soiSearch("Titre ou artiste") + `<p class="pass"><button class="alt" data-soi="dpass">Je passe</button></p>`);
    }else{ const s = g.solution || {}, F = s.finders || [], me = soiR.me && soiR.me.player, f = F.find(x => x.player === me);
      h = `<h1>C'était…</h1><div class="card"><p class="big" style="font-size:1.6em">${esc(s.title)}<br><small>${esc(s.artist)}${s.year ? " · " + esc(s.year) : ""}</small></p></div>${M.length ? soiDemiCells(g, -1) : ""}${f ? `<p class="bmsg">${f.step === "p0" ? "0,1 seconde ! Impossible ! 🤯" : `Trouvé en ${SOI_PAL[+f.step.slice(1)]} s`}</p>` : ""}${soiPts(g)}${soiReact()}`; }
  }else if(k === "paroles"){
    h = soiPar(g);
  }else if(k === "proche" || k === "pareil"){
    h = soiAsk(g);
  }else if(k === "stars"){
    h = `<h1>Cette star est née le même jour que…</h1>${soiCd(g)}` + (g.step === "main" && !g.closed ? (sent ? `${soiSentBox(typeof sent === "string" ? esc(sent) : "Envoyé")}` : soiPeopleGrid("ans:main")) : `<p class="muted">Regarde la télé</p>${soiReact()}`);
  }else if(k === "qdlf"){
    h = `<h1>${esc(g.payload.text || "Qui dans la famille… ?")}</h1>${soiCd(g)}` + (g.step === "main" && !g.closed ? (sent ? `${soiSentBox(typeof sent === "string" ? esc(sent) : "Envoyé")}` : soiPeopleGrid("ans:main")) : `${g.step === "answer" ? soiPts(g) : ""}<p class="muted">Regarde la télé</p>${soiReact()}`);
  }
  return `<div>${h}</div>`;
}
function soiRanking(){
  if(soiHid()) return `<h1>Classement</h1><p class="muted">🤫 Censuré jusqu'au podium. Tes points comptent toujours !</p><div class="hid" aria-hidden="true">${(soiR.board || []).map((p, i) => `<div class="rank"><span class="n">?</span><span class="av">?</span><i class="cens" style="width:${[38, 26, 44, 31, 22][i % 5]}%"></i><span class="s"><i class="cens" style="width:2.4em"></i></span></div>`).join("")}</div>`;
  const me = soiR.me && soiR.me.player;
  const T = (((soiR.state || {}).teams || {}).list) || [], mt = soiR.me && soiR.me.team ? soiR.me.team.idx : -1;
  const teams = T.length ? `<h2>Équipes</h2><div class="teamrank">${T.slice().map((t, i) => ({t, i})).sort((x, y) => x.t.rank - y.t.rank || x.i - y.i).map(({t, i}) => `<div class="rank${i === mt ? " me" : ""}"><span class="n">${t.rank}</span><span class="em">${esc(t.emoji)}</span><span>${esc(t.name)}</span><span class="s">${t.score}</span></div>`).join("")}</div><h2>Joueurs</h2>` : "";
  return `<h1>Classement</h1>` + teams + (soiR.board || []).map(p => `<div class="rank${p.player === me ? " me" : ""}"><span class="n">${p.score > 0 ? p.rank : "–"}</span>${soiAv((p.members || [])[0], (p.names || [])[0] || p.label)}<span>${esc(p.label)}</span><span class="s">${p.score}</span></div>`).join("");
}

/* ---------- Ma mission ---------- */
let soiSee = 0;   // lisible 12 s après un toucher, puis cachée toute seule
function soiMission(){
  if(!soiMis) { soiLoadMis(); return `<h1>Ma mission</h1><p class="muted">Un instant…</p>`; }
  const m = soiMis;
  if(!m.text) return `<h1>Ma mission</h1><p class="muted">Ta mission arrive bientôt.</p>`;
  return `<h1>Ma mission</h1><div class="card"><div class="mis${soiSee ? " hold" : ""}" ${soiSee ? "" : 'aria-hidden="true"'}>${esc(soiSee ? m.text : "Ta mission secrète est cachée ici. Touche le bouton pour la lire.")}</div></div>
    <p><button class="alt" data-soi="see">${soiSee ? "🙈 Cacher" : "👀 Lire ma mission"}</button></p>
    ${m.closed ? `<p class="muted">Carnet fermé : ${m.done ? "mission accomplie" : "mission non accomplie"}.</p>` :
      m.done ? `<div class="card">Mission accomplie !${m.note ? `<br><small>${esc(m.note)}</small>` : ""}</div><p><button class="alt" data-soi="undone">Je me suis trompé</button></p>`
      : `<input type="text" id="soinote" maxlength="140" placeholder="Une petite phrase (facultatif)"><p><button data-soi="done">C'est fait !</button></p>${m.left > 0 ? `<div class="card"><p>Elle ne te plaît pas ? Tu peux en changer <b>${m.left === 1 ? "encore une fois" : m.left + " fois"}</b>. Attention : tu ne pourras pas reprendre l'ancienne.</p><button class="alt" data-soi="swap:${m.left}" data-arm="1">🔄 Changer de mission</button></div>` : m.left === 0 ? `<p class="muted">Tu as déjà changé deux fois : c'est ta mission pour la soirée.</p>` : ""}`}`;
}
async function soiLoadMis(){ if(soiLoadMis.busy) return; soiLoadMis.busy = 1; try{ const m = await api("noel_soiree_mission"); soiMis = m; soiRender(); }catch(e){} finally{ soiLoadMis.busy = 0; } }

/* ---------- Carnet d'enquête : un texte libre par personne, enregistré tout seul ---------- */
let soiNt = {};   // ce qui est tapé ici, par personne : {text, dirty, busy, t, msg}
const soiNtText = id => soiNt[id] ? soiNt[id].text : ((soiCar && soiCar.notes || []).find(x => x.target === id) || {}).text || "";
function soiCarnet(){
  if(!soiCar){ soiLoadCar(); return `<h1>Carnet d'enquête</h1><p class="muted">Un instant…</p>`; }
  const c = soiCar;
  return `<h1>Carnet d'enquête</h1><p class="muted">${c.closed ? "Carnet fermé : tu ne peux plus rien changer." : "À ton avis, quelle est la mission secrète de chacun ? Écris ce que tu veux, ça s'enregistre tout seul. Les autres joueurs ne le voient pas : seul l'animateur lira tes notes, aux révélations."}</p>` +
    (c.players || []).map(p => { const t = soiNtText(p.id), nm = (p.members || [])[0];
      return `<div class="card"><label class="cnl" for="cn${p.id}">${soiAv(nm, p.label)}<b>${esc(p.label)}</b></label>${c.closed ? `<p>${t ? esc(t) : "Rien écrit."}</p>` :
        `<textarea id="cn${p.id}" data-soin="${p.id}" rows="2" maxlength="500" placeholder="Je pense que…">${esc(t)}</textarea><small class="cns" role="status" data-soins="${p.id}">${esc((soiNt[p.id] || {}).msg || "")}</small>`}</div>`; }).join("");
}
function soiNtSay(id, msg){ if(soiNt[id]) soiNt[id].msg = msg; const e = document.querySelector(`[data-soins="${id}"]`); if(e) e.textContent = msg; }
function soiNtIn(el){ const id = +el.dataset.soin, n = soiNt[id] || (soiNt[id] = {}); n.text = el.value; n.dirty = true; soiNtSay(id, ""); clearTimeout(n.t); n.t = setTimeout(() => soiNtSave(id), 1000); }
async function soiNtSave(id){
  const n = soiNt[id]; if(!n || !n.dirty || n.busy) return;
  clearTimeout(n.t); n.busy = true; n.dirty = false; let bad = "";
  try{ await soiSend("noel_soiree_note", {p_target: id, p_text: n.text}); if(!n.dirty) soiNtSay(id, "✓ Enregistré"); }
  catch(er){ bad = er && er.code || "net"; }
  n.busy = false;
  if(bad === "closed"){ soiNt = {}; soiCar = null; soiDraw.last = null; if(document.activeElement && document.activeElement.dataset.soin) document.activeElement.blur(); toast("Trop tard : le carnet est fermé."); soiRender(); return; }
  if(bad){ n.dirty = true; soiNtSay(id, "Pas encore enregistré, je réessaie…"); n.t = setTimeout(() => soiNtSave(id), 4000); return; }
  if(n.dirty) soiNtSave(id);
}
const soiNtFlush = () => Object.keys(soiNt).forEach(id => soiNtSave(+id));
// 0,1 seconde : une tentative par extrait, mes six cases ; le champ reste ouvert d'un extrait à l'autre (on peut taper en attendant le suivant)
const SOI_PAL = ["0,1", "0,5", "2", "4", "8", "15"], SOI_PALP = [12, 10, 8, 6, 4, 2];
let soiDm = {key: "", msg: "", busy: false}, soiCat = null, soiCatAsk = false;
const soiDemiKind = m => !m ? "" : m.title ? "t" : m.artist ? "a" : m.pass ? "p" : "x";
const soiDemiCells = (g, cur) => `<div class="dcs">${SOI_PAL.map((l, i) => { const k = soiDemiKind((g.mine || {})["p" + i]); return `<span class="${k || (i === cur ? "cur" : "")}"><i aria-label="${{t: "trouvé", a: "bon artiste", x: "raté", p: "passé"}[k] || "à venir"}">${{t: "✓", a: "♪", x: "✕", p: "–"}[k] || ""}</i><small>${l} s</small></span>`; }).join("")}</div>`;
function soiDemiZone(g){
  const i = +g.step.slice(1), M = g.mine || {}, m = M[g.step], w = Object.keys(M).find(k => M[k].title), hint = Object.values(M).some(x => x.artist);
  if(w) return `<h1>Trouvé !</h1>${soiDemiCells(g, -1)}${soiSentBox(w === "p0" ? "En 0,1 seconde ! 🤯" : `En ${SOI_PAL[+w.slice(1)]} s, bravo !`)}<p class="muted">Chut 🤫 Les autres cherchent encore.</p>`;
  const last = i === 5, key = g.item + ":" + g.step, next = last ? "La réponse arrive…" : "L'extrait plus long arrive…";
  const msg = soiDm.key === key && soiDm.msg ? soiDm.msg : m ? (m.pass ? "Tu passes. " + next : m.artist ? "C'est bien l'artiste ! Trouve la chanson." : `« ${m.text} » : non. ${next}`) : hint ? "Tu as l'artiste. Il manque le titre !" : "";
  return `<h1>${SOI_PAL[i]} seconde${i > 1 ? "s" : ""}</h1><div class="drow">${soiCd(g)}<span class="dpts">${SOI_PALP[i]} points</span></div>${soiDemiCells(g, i)}<p class="bmsg" role="status">${esc(g.closed ? "Pause" : msg)}</p>`;
}
async function soiDemiSend(g, pass){
  const i = document.getElementById("soitxt"), t = pass ? "" : (i && i.value || "").trim(), key = g.item + ":" + g.step; if((!pass && !t) || soiDm.busy) return; if(i && !pass) i.focus();
  if((g.mine || {})[g.step]){ soiDm = {key, msg: "Une seule réponse par extrait : garde-la pour le suivant.", busy: false}; return soiRender(); }
  soiDm = {key, msg: "J'envoie…", busy: true}; soiSay(soiDm.msg);
  try{
    const r = await soiSend("noel_soiree_answer", {p_item: g.item, p_step: g.step, p_value: pass ? {pass: true} : {text: t}}), now = soiR && soiR.state && soiR.state.game;
    if(now && now.item === g.item) now.mine = {...(now.mine || {}), [g.step]: {text: t, pass, title: r.title, artist: r.artist}};
    if(!pass){ soiTxt = ""; if(i) i.value = ""; soiSug(); }
    soiDm.msg = "";
    if(navigator.vibrate) navigator.vibrate(r.title ? [40, 40, 40, 40, 120] : r.artist ? [30, 40, 60] : 15);
  }catch(er){ if(er.code === "closed" || er.code === "too_late") soiDm.msg = "Trop tard pour celui-là, tente le suivant !"; else{ soiDm.msg = ""; if(er.code !== "taken") soiErr(er); } }
  soiDm.busy = false; soiSay(""); soiRender();
}
// Les titres proposés en tapant, comme dans les vrais jeux : un grand catalogue, lu une fois
const soiPlain = s => String(s).normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/œ/g, "oe").replace(/[^a-z0-9]+/g, " ").trim();
async function soiDemiCat(){ if(soiCat || soiCatAsk) return; soiCatAsk = true; try{ const r = await api("noel_soiree_catalogue"); soiArt = null; soiCat = (r.list || []).map(t => [t, " " + soiPlain(t)]); soiSug(); }catch(e){ setTimeout(() => { soiCatAsk = false; }, 4000); } }
// Chercher et toucher (blind test et 0,1 seconde) : deux lettres suffisent, un toucher envoie. Les fautes sont tolérées ; ce qui n'est pas dans la liste part quand même.
const soiSearch = ph => `<input type="text" id="soitxt" class="find" maxlength="80" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false" enterkeyhint="go" aria-label="${ph} : tape quelques lettres, puis touche ta réponse" placeholder="${ph}…" value="${esc(soiTxt)}"><div class="sug" aria-live="polite">${soiSugHtml()}</div>`;
function soiNear(w, x){   // w ressemble au début du mot x, à une faute près (deux pour un mot long)
  const tol = w.length > 7 ? 2 : w.length > 3 ? 1 : 0; if(!tol) return x.startsWith(w); if(w[0] !== x[0] || x.length < w.length - tol) return false;
  let P = Array.from({length: x.length + 1}, (_, i) => i);
  for(let a = 1; a <= w.length; a++){ const N = [a]; for(let b = 1; b <= x.length; b++) N[b] = Math.min(P[b] + 1, N[b - 1] + 1, P[b - 1] + (w[a - 1] === x[b - 1] ? 0 : 1)); P = N; }
  return Math.min(...P) <= tol;
}
function soiFind(q, L){   // L : [texte, " " + texte simplifié] ; renvoie [trouvés, exact ?]
  const W = q.split(" "), J = W.join(""), top = X => X.sort((a, b) => b[1].startsWith(" " + q) - a[1].startsWith(" " + q));
  const E = L.filter(x => W.every(w => x[1].includes(" " + w)) || (J.length > 3 && x[1].replace(/ /g, "").includes(J)));
  return E.length ? [top(E), true] : [L.filter(x => { const M = x[1].trim().split(" "); return W.every(w => M.some(y => soiNear(w, y))); }), false];
}
// Blind test : le titre et l'artiste sont deux réponses à part (choix de Dorian) ; jamais montrés ensemble, et chercher un artiste ne donne pas ses chansons.
let soiArt = null, soiTit = null;
function soiSugHtml(){
  const q = soiPlain(soiTxt), g = soiR && soiR.state && soiR.state.game; if(q.length < 2 || !soiCat || !g) return "";
  const bl = g.kind === "blind", m = g.mine || {}, btn = (v, h, c) => `<button${c ? ` class="${c}"` : ""} data-soi="pick:${esc(v)}">${h}</button>`;
  const raw = ok => ok || q.length < 3 ? "" : btn(soiTxt.trim(), `Envoyer « ${esc(soiTxt.trim())} »`, "raw");
  const cut = x => { const k = x.lastIndexOf(" — "); return k < 0 ? [x, ""] : [x.slice(0, k), x.slice(k + 3)]; };
  if(!bl){
    const [S, ok] = soiFind(q, soiCat);
    return S.slice(0, 5).map(x => { const [t, a] = cut(x[0]); return btn(x[0], esc(t) + (a ? `<small>${esc(a)}</small>` : "")); }).join("") + raw(ok);
  }
  if(!soiArt){
    const uniq = L => { const seen = {}; return L.map(t => [t, " " + soiPlain(t)]).filter(x => x[1] !== " " && !seen[x[1]] && (seen[x[1]] = 1)).sort((a, b) => a[1] < b[1] ? -1 : 1); };
    soiArt = uniq(soiCat.map(x => cut(x[0])[1])); soiTit = uniq(soiCat.map(x => cut(x[0])[0]));
  }
  const none = [[], false], [T, okT] = m.title ? none : soiFind(q, soiTit), [A, okA] = m.artist ? none : soiFind(q, soiArt), ok = okT || okA;
  const t = okT || !okA ? T : [], a = okA || !okT ? A : [];   // une vraie trouvaille d'un côté : pas d'à-peu-près de l'autre
  const na = Math.min(a.length, Math.max(2, 5 - t.length)), first = L => L.length && L[0][1].startsWith(" " + q);
  const ht = t.slice(0, 5 - na).map(x => btn(x[0], `${esc(x[0])}<small>chanson</small>`, "tit")).join(""), ha = a.slice(0, na).map(x => btn(x[0], `${esc(x[0])}<small>artiste</small>`, "art")).join("");
  return (first(t) || !first(a) ? ht + ha : ha + ht) + raw(ok);
}
// Le plus proche (un nombre) et Tous pareil (quelques mots) : on envoie, on peut changer d'avis ; ce qui est écrit sans être envoyé part tout seul à la fin
let soiAskMe = null, soiAk = {item: 0, busy: false, auto: 0, seen: 0};
const soiNumF = (n, y) => y ? String(Math.round(n)) : Number(n).toLocaleString("fr-FR", {maximumFractionDigits: 2});
function soiNum(t){ let s = String(t).replace(/[\s\u00a0\u202f']/g, ""); if(/^\d{1,3}(\.\d{3})+$/.test(s)) s = s.replace(/\./g, ""); s = s.replace(",", "."); return /^\d+(\.\d*)?$/.test(s) && +s <= 1e12 ? +s : null; }
const soiAkText = (g, v) => g.kind === "proche" ? soiNumF(v.n, g.payload.year) + (g.payload.unit ? " " + g.payload.unit : "") : v.text;
const soiAkVal = g => { const t = soiTxt.trim(); if(!t) return null; if(g.kind === "proche"){ const n = soiNum(t); return n == null || (g.payload.year && t.length < 4) ? null : {n}; } return soiPlain(t) ? {text: t.slice(0, g.kind === "paroles" ? 200 : 40)} : null; };
const soiAkSame = (g, v) => !!g.mine && (g.kind === "proche" ? +g.mine.n === v.n : g.mine.text === v.text);
function soiAskNew(g){ if(soiAk.item === g.item) return; soiAk = {item: g.item, busy: false, auto: 0, seen: 0, other: false}; soiTxt = g.mine ? (g.kind === "proche" ? String(+g.mine.n).replace(".", ",") : g.mine.text || "") : ""; }
const soiParW = t => String(t || "").trim().split(/[\s-]+/).filter(w => soiPlain(w));
// Les paroles : une case par mot à trouver, qui se remplit pendant qu'on écrit
function soiParZone(g){
  const v = soiAkVal(g), W = soiParW(g.closed ? g.mine && g.mine.text : soiTxt || g.mine && g.mine.text), n = g.payload.n, more = W.length - n;
  const box = `<div class="pws" aria-hidden="true">${Array.from({length: n}, (_, i) => `<span class="${W[i] ? "on" : ""}">${esc(W[i] || "")}</span>`).join("")}${more > 0 ? `<span class="more">+ ${more}</span>` : ""}</div>`;
  return box + `<p class="bmsg" role="status">${g.closed ? (g.mine ? "✓ C'est envoyé !" : "C'est fini !") : g.mine && (!v || soiAkSame(g, v)) ? "✓ Envoyé ! Tu peux encore changer." : more > 0 ? "Il y a des mots en trop" : `${n} mot${n > 1 ? "s" : ""} à trouver`}</p>`;
}
function soiPar(g){
  soiAskNew(g); const p = g.payload, me = g.mine;
  if(g.step === "main") return `<h1>Écris la suite !</h1>${soiCd(g)}<p class="bef">${p.before ? `« ${esc(p.before)}… »` : esc(p.title)}</p><!--z-->${soiParZone(g)}<!--/z-->${g.closed ? "" : `<div class="nrow"><input type="text" id="soitxt" maxlength="200" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false" enterkeyhint="send" aria-label="Les paroles qui manquent" placeholder="Les paroles…" style="text-align:left;font-size:1.25em" value="${esc(soiTxt)}"></div><p><button data-soi="asend">${me ? "Changer" : "Envoyer"}</button></p>`}`;
  const s = g.solution || {};   // le téléphone attend que la chanson ait chanté la phrase à la télé
  if(!soiAk.seen){ soiAk.seen = Date.now() + ((+s.wait || 6) + 1.8) * 1000; setTimeout(soiRender, soiAk.seen - Date.now() + 60); }
  if(Date.now() < soiAk.seen) return `<h1>Écoute bien…</h1>${me ? `<div class="card"><p style="margin:0"><small>Toi</small><br><b>${esc(me.text)}</b></p></div>` : `<p class="muted">Tu n'as pas répondu</p>`}${soiReact()}`;
  const H = me && me.hits || [], W = soiParW(s.text);
  return `<h1>${!me ? "C'était…" : H.length >= W.length ? "Tout juste ! 🎤" : H.length ? `${H.length} mot${H.length > 1 ? "s" : ""} sur ${W.length}` : "Raté !"}</h1><div class="card"><div class="pws">${W.map((w, i) => `<span class="${!me || H.indexOf(i) >= 0 ? "on" : ""}">${esc(w)}</span>`).join("")}</div>${me ? `<p style="margin:8px 0 0"><small>Toi : ${esc(me.text)}</small></p>` : ""}</div>${soiPts(g)}${soiReact()}`;
}
function soiAskZone(g){
  const v = soiAkVal(g), pr = g.kind === "proche";
  if(g.closed) return `<p class="bmsg">C'est fini !</p>${g.mine ? soiSentBox(esc(soiAkText(g, g.mine))) : ""}`;
  if(pr && g.mine && (!v || soiAkSame(g, v))) return `<p class="bmsg ok" role="status">✓ Envoyé : ${esc(soiAkText(g, g.mine))}</p>`;
  if(g.mine && (!v || soiAkSame(g, v))) return `${soiSentBox(esc(soiAkText(g, g.mine)))}<p class="muted">Envoyé ! Tu peux encore changer.</p>`;
  return `<p class="bmsg" role="status">${pr && soiTxt.trim() ? (v ? esc(soiAkText(g, v)) : g.payload.year ? "4 chiffres" : "Un nombre, en chiffres") : g.mine ? `Envoyé : ${esc(soiAkText(g, g.mine))}` : ""}</p>`;
}
function soiAsk(g){
  soiAskNew(g); const pr = g.kind === "proche";
  if(g.step === "main"){
    const head = `<h1>${esc(g.payload.text)}</h1>${soiCd(g)}`, C = g.payload.choices || [], cur = soiAk.busy && soiTxt ? soiTxt.trim() : g.mine && g.mine.text, z = `<!--z-->${soiAskZone(g)}<!--/z-->`;
    if(g.closed) return head + z;
    const inp = at => `<input type="text" id="soitxt" ${at} autocomplete="off" autocorrect="off" spellcheck="false" enterkeyhint="send" aria-label="Ta réponse" value="${esc(soiTxt)}">`;
    if(pr) return `<h1 class="q">${esc(g.payload.text)}</h1><div class="drow">${soiCd(g)}${z}</div><div class="nrow">${inp(`${"ontouchstart" in window ? "readonly tabindex=\"-1\"" : ""} inputmode="none" maxlength="18" placeholder="Ton nombre"`)}${g.payload.unit ? `<b>${esc(g.payload.unit)}</b>` : ""}</div><div class="pad">${["1", "2", "3", "4", "5", "6", "7", "8", "9", g.payload.year ? "" : ",", "0", "del"].map(k => k ? `<button data-soi="pad:${k}"${k === "del" ? ` class="alt" aria-label="Effacer un chiffre"` : k === "," ? ` aria-label="virgule"` : ""}>${k === "del" ? "⌫" : k}</button>` : "<span></span>").join("")}</div><p><button data-soi="asend">${g.mine ? "Changer" : "Envoyer"}</button></p>`;
    if(!C.length || soiAk.other) return `${head}<p class="muted">Dis comme les autres !</p>${z}<div class="nrow">${inp(`maxlength="40" autocapitalize="sentences" placeholder="Ta réponse"`)}</div><p><button data-soi="asend">${cur ? "Changer" : "Envoyer"}</button></p>${C.length ? `<p><button class="alt" data-soi="chs">Revoir les choix</button></p>` : ""}`;
    const own = cur && !C.includes(cur);   // une réponse à soi prend la place de « Autre chose… »
    return `${head}<p class="muted">Dis comme les autres !</p><div class="chs">${C.map(c => `<button class="${cur === c ? "on" : ""}" aria-pressed="${cur === c}" data-soi="ch:${esc(c)}">${esc(c)}</button>`).join("")}<button class="${own ? "on" : "oth"}" data-soi="other">${own ? esc(cur) + " ✏️" : "Autre chose…"}</button></div>${cur ? `<p class="muted">${soiAk.busy ? "J'envoie…" : "✓ Envoyé ! Tu peux encore changer."}</p>` : ""}`;
  }
  // La télé fait durer le plaisir : le téléphone attend qu'elle ait fini
  if(!soiAk.seen){ soiAk.seen = Date.now() + (pr ? 5600 : 3200); setTimeout(soiRender, soiAk.seen - Date.now() + 60); }
  if(Date.now() < soiAk.seen) return `<h1>${esc(g.payload.text)}</h1>${g.mine ? soiSentBox(esc(soiAkText(g, g.mine))) : ""}<p class="muted">Regarde la télé…</p>${soiReact()}`;
  if(pr){ const s = g.solution || {}, r = g.mine && g.mine.rank, ex = g.mine && +g.mine.n === +s.answer;
    return `<h1>C'était…</h1><div class="card"><p class="big">${esc(soiAkText(g, {n: s.answer}))}</p>${s.fact ? `<p style="text-align:center;margin:0"><small>${esc(s.fact)}</small></p>` : ""}</div>${g.mine ? `<p class="bmsg">${ex ? "Pile ! 🎯" : r === 1 ? "Tu es au plus près !" : `Toi : ${esc(soiAkText(g, g.mine))} · ${r}e`}</p>` : `<p class="muted">Tu n'as pas répondu</p>`}${soiPts(g)}${soiReact()}`; }
  const me = soiR.me && soiR.me.player, G = (g.groups || []).find(x => x.players.includes(me)), oth = G ? G.players.filter(p => p !== me).map(p => ((soiR.board || []).find(b => b.player === p) || {}).label).filter(Boolean) : [];
  return `<h1>${!G ? "Tu n'as pas répondu" : oth.length ? `Vous êtes ${oth.length + 1} !` : "Tout seul ! 🦄"}</h1>${G ? `<div class="card"><p class="big" style="font-size:1.6em">${esc(G.label || g.mine && g.mine.text || "")}</p>${oth.length ? `<p style="text-align:center;margin:0"><small>Avec ${esc(oth.length > 1 ? oth.slice(0, -1).join(", ") + " et " + oth[oth.length - 1] : oth[0])}</small></p>` : ""}</div>` : ""}${soiPts(g)}${soiReact()}`;
}
async function soiAskSend(g, auto){
  const i = document.getElementById("soitxt"), v = soiAkVal(g); if(!v){ if(!auto && i) i.focus(); return; } if(soiAk.busy || soiAkSame(g, v)) return; soiAk.busy = true; if(!auto) soiRender(); soiSay("J'envoie…");
  try{ await soiSend("noel_soiree_answer", {p_item: g.item, p_step: "main", p_value: v}); const now = soiR && soiR.state && soiR.state.game; if(now && now.item === g.item) now.mine = v; if(!auto){ soiAk.other = false; if(i) i.blur(); } if(navigator.vibrate) navigator.vibrate(15); }
  catch(er){ if(!auto) soiErr(er); }
  soiAk.busy = false; soiRender();
}
async function soiLoadCar(){ if(soiLoadCar.busy) return; soiLoadCar.busy = 1; try{ const c = await api("noel_soiree_carnet"); Object.keys(soiNt).forEach(id => { if(!soiNt[id].dirty && !soiNt[id].busy) delete soiNt[id]; }); soiCar = c; soiRender(); }catch(e){} finally{ soiLoadCar.busy = 0; } }

/* ---------- Télécommande ---------- */
const soiGroup = () => (soiAdm && soiAdm.group) || (soiR && soiR.group) || 0;
const soiCtl = (action, args) => api("noel_soiree_control", {p_group: soiGroup(), p_action: action, p_args: args || {}}).then(r => { soiV = null; return r; }).catch(e => { if(e && /^(closed|nothing)$/.test(e.code)) return {error: e.code}; soiErr(e); });
/* Télécommande : en haut ce que montre la télé et UN gros bouton qui dit ce qu'il va faire ; dessous, des tuiles (jeux, moments, écrans d'attente). */
const SOI_JX = {blind: ["🎵", "Blind test", "Morceau suivant"], demi: ["⚡", "0,1 seconde", "Morceau suivant"], paroles: ["🎤", "Les paroles", "Chanson suivante"], proche: ["🎯", "Le plus proche", "Question suivante"], pareil: ["💬", "Tous pareil", "Question suivante"],
  stars: ["⭐", "Stars", "Star suivante"], qdlf: ["👪", "Qui dans la famille", "Question suivante"]};
const SOI_WT = {debut: ["🎬", "Ça commence"], pause: ["⏸️", "Pause"], repas: ["🍽️", "À table"], cadeaux: ["⏰", "Compte à rebours"], antenne: ["📋", "Programme"], classement: ["📊", "Classement"], fin: ["👋", "Au revoir"], noir: ["🌙", "Écran noir"]};
const SOI_SC = {vote: "Vote du jeu", antenne: "Programme", repas: "À table", transition: "Annonce", classement: "Classement", podium: "Podium", reveal: "Révélations", wrapped: "Wrapped"};
const soiAct = (action, args) => esc("c:" + action + (args ? ":" + JSON.stringify(args) : ""));
const soiLeft = (a, k) => (a.items || []).filter(i => i.game === k && !i.done && !i.skipped);
const soiKeyName = (st, k) => SOI_JX[k] ? SOI_JX[k][1] : k === "reveal" ? "les révélations" : ((st.program || []).find(p => p.key === k) || {}).title || k;
// La suite du programme : la première partie pas encore faite (un jeu sans question restante est passé)
const soiSuite = (a, st, not) => ((st.program || []).find(p => !p.done && !p.skipped && p.key !== not && (!SOI_JX[p.key] || soiLeft(a, p.key).length)) || {}).key || "";
const soiGoto = k => k === "repas" ? soiAct("screen", {screen: "repas"}) : SOI_JX[k] || k === "reveal" ? soiAct("screen", {screen: "transition", key: k}) : soiAct("screen", {screen: k === "wrapped" || k === "podium" ? k : "antenne"});
// Le gros bouton : [ce qu'il va faire, l'action], puis les autres choix du moment
function soiBig(a, st, g){
  const cur = st.last && soiLeft(a, st.last).length ? st.last : "", nx = soiSuite(a, st, cur), go = k => soiAct("open", {game: k}), O = [];
  const pass = k => k && O.push([k === "repas" ? "À table !" : "Passer à : " + soiKeyName(st, k), soiGoto(k)]);
  const nv = (st.program || []).filter(p => !p.skipped && SOI_JX[p.key] && soiLeft(a, p.key).length).length;
  if(st.screen === "vote" && st.vote){ const v = st.vote, w = v.winner;
    if(!v.closed) return {b: ["Fermer le vote", "poll:close"], o: O};
    if(SOI_JX[w] && soiLeft(a, w).length) return {b: ["Annoncer : " + SOI_JX[w][1], soiGoto(w)], o: [["Refaire le vote", "poll:open"]]}; }
  // À chaque choix de jeu, on vote (tant qu'il en reste au moins deux) ; continuer ou passer à table reste possible à côté
  if(nv >= 2 && !st.revealed && st.screen !== "vote" && /^(classement|antenne|repas|attente)$/.test(st.screen || "antenne") && (st.wait || {}).k !== "fin"){
    if(cur) O.push([SOI_JX[cur][2], go(cur)]);
    if(nx === "repas") pass(nx);
    return {b: ["🗳️ Voter pour le prochain jeu", "poll:open"], o: O}; }
  if(st.screen === "game" && g){
    const nextA = soiAct("next", {chain: true, step: g.step, item: g.item});   // l'étape quittée part avec : deux touchers trop rapides n'avancent qu'une fois
    if(g.kind === "demi" && /^p\d$/.test(g.step)){ const i = +g.step.slice(1); if(i < 5) O.push(["Révéler la chanson", "c:reveal_song"]); return {b: [i < 5 ? `Plus long (${SOI_PAL[i + 1]} s)` : "Voir la réponse", nextA], o: O}; }
    if(/^(main|bonus)$/.test(g.step)) return {b: ["Voir la réponse", nextA], o: O};
    const it = (a.items || []).find(i => i.id === g.item) || {}, born = ((it.secret || {}).born || []).length;
    if(g.kind === "blind" && g.step === "answer" && born) return {b: ["Bonus : qui est né cette année-là ?", nextA], o: O};
    const n = (a.items || []).filter(i => i.game === g.kind && !i.skipped && (i.done || i.id === g.item)).length, more = soiLeft(a, g.kind).some(i => i.id !== g.item);
    if(/^(blind|demi|proche|pareil|paroles)$/.test(g.kind) && more && n % 5){ O.push(["Classement", soiAct("screen", {screen: "classement"})]); pass(soiSuite(a, st, g.kind)); return {b: [SOI_JX[g.kind][2], nextA], o: O}; }
    return {b: ["Voir le classement", nextA], o: O};
  }
  if(st.screen === "transition"){ const k = st.next || soiSuite(a, st, "");
    if(SOI_JX[k] && soiLeft(a, k).length) return {b: ["Commencer : " + SOI_JX[k][1], go(k)], o: O};
    if(k === "reveal") return {b: ["Commencer les révélations", "c:reveal_begin"], o: O}; }
  if(st.screen === "reveal" && st.reveal){ const r = st.reveal, last = r.idx + 1 >= (r.order || []).length;
    return {b: [r.stage === "mission" ? "Réussie ou ratée ?" : r.stage === "result" ? "Qui l'a démasqué ?" : last ? "Voir le classement" : "Personne suivante", "c:reveal_next"], o: O}; }
  if(st.screen === "wrapped") return {b: ["Scène suivante", soiAct("next")], o: [["◀ Précédente", "c:prev"], ["Depuis le début", soiAct("wrapped_scene", {scene: 0})], ["Au revoir", soiAct("screen", {screen: "attente", k: "fin"})]]};
  if(st.screen === "attente" && (st.wait || {}).k === "fin") return st.cards ? {b: ["Écran noir", soiAct("screen", {screen: "attente", k: "noir"})], o: O} : {b: ["Envoyer les cartes du Wrapped", soiAct("cards", {on: true})], o: O};
  if(st.screen === "podium") return {b: ["Lancer le Wrapped", soiGoto("wrapped")], o: O};
  if(st.revealed && !cur){ pass(nx); return {b: ["Voir le podium", soiGoto("podium")], o: O}; }   // les missions sont dévoilées : on finit
  if(cur){ pass(nx); return {b: [st.screen === "classement" ? SOI_JX[cur][2] : "Reprendre : " + SOI_JX[cur][1], go(cur)], o: O}; }
  if(nx) return {b: [nx === "repas" ? "À table !" : "Annoncer : " + soiKeyName(st, nx), soiGoto(nx)], o: O};
  return {b: ["Voir le podium", soiGoto("podium")], o: O};
}
function soiOnTv(st, g){   // ce que montre la télé, en mots simples
  if(st.screen === "game" && g) return [(SOI_JX[g.kind] || ["", g.kind])[0], (SOI_JX[g.kind] || ["", g.kind])[1], ({main: "question en cours", answer: "la réponse", bonus: "question bonus", bonus_answer: "réponse du bonus"}[g.step]) || (/^p\d$/.test(g.step || "") ? "extrait de " + SOI_PAL[+g.step.slice(1)] + " s" : "")];
  if(st.screen === "attente"){ const w = SOI_WT[(st.wait || {}).k] || ["", "Attente"]; return [w[0], w[1], ""]; }
  if(st.screen === "transition") return ["📣", "Annonce : " + soiKeyName(st, st.next || ((st.program || []).find(p => !p.done && !p.skipped) || {}).key || "la suite"), ""];
  return [(SOI_WT[st.screen] || {vote: ["🗳️"], podium: ["🏆"], reveal: ["🕵️"], wrapped: ["🎁"]}[st.screen] || ["📺"])[0], SOI_SC[st.screen] || "—", st.screen === "reveal" && st.reveal ? `${st.reveal.idx + 1} sur ${(st.reveal.order || []).length}` : ""];
}
function soiRemote(){
  const a = soiAdm || {}, st = Object.assign({}, a.state || {}, soiR && soiR.state && soiR.state.screen === "vote" ? {vote: soiR.state.vote} : {}), g = st.screen === "game" ? st.game : null, ready = !!(a.items || []).length, tabs = [["tele", "📺", "Télé"], ["joueurs", "👥", "Joueurs"], ["mis", "🕵️", "Missions"], ["reg", "⚙️", "Réglages"]];
  if(!tabs.some(t => t[0] === soiAT)) soiAT = "tele";
  const act = (a.players || []).filter(p => p.active), nAll = act.length, W = a.waiting || [], open = a.phase === "soiree" || a.phase === "wrapped";
  let top;
  if(soiAdm && !ready) top = `<p class="now"><b>Le contenu n'est pas encore là</b></p><button class="next" data-soi="at:reg">Préparer la soirée</button>`;
  else {
    const [ic, name, sub] = soiOnTv(st, g), B = soiBig(a, st, g), live = g && g.deadline_at && !g.closed;
    const info = st.screen === "vote" && st.vote ? (st.vote.closed ? "Gagnant : " + esc((SOI_JX[st.vote.winner] || ["", "?"])[1]) : `${(st.vote.voted || []).length}/${nAll} ont voté`) : !g ? (st.screen === "wrapped" && st.quiz ? `${esc(st.quiz.text)} · ${st.quiz.closed ? "réponse donnée" : `${st.quiz.n || 0}/${st.quiz.of || "?"} ont répondu`}` : "")
      : g.kind === "blind" && g.step === "main" ? `${(g.finders || []).length || (a.answers || []).filter(r => r.correct).length} sur ${nAll} ont trouvé quelque chose` : /answer$/.test(g.step || "") ? "" : `${nAll - W.length}/${nAll} ont répondu${W.length && W.length <= 4 ? " · on attend " + esc(W.join(", ")) : ""}`;
    const sol = soiSong(a, g) || soiSol(a, g), halt = g && g.closed && !/answer$/.test(g.step || "") ? (g.kind === "demi" ? " · en pause" : " · réponses fermées") : "";
    top = `<div class="tv"><i>${ic}</i><span><small>À la télé${sub ? " · " + esc(sub) : ""}${halt}</small><b>${esc(name)}</b>${sol ? `<small class="sol">${sol}</small>` : ""}</span>${live ? `<span class="cd" data-soicd="${esc(g.deadline_at)}"></span>` : st.screen === "attente" && (st.wait || {}).until ? `<span class="cd" data-soims="${esc(st.wait.until)}"></span>` : ""}</div>${info ? `<p>${info}</p>` : ""}
      ${open ? `<button class="next" data-soi="${B.b[1]}">${esc(B.b[0])}</button>${B.o.length ? `<div class="row">${B.o.map(o => `<button data-soi="${o[1]}">${esc(o[0])}</button>`).join("")}</div>` : ""}` : `<button class="next" data-soi="ph:soiree">Ouvrir la soirée sur les téléphones</button>`}
      <div class="row sm">${st.screen === "attente" && (st.wait || {}).k === "pause" ? "" : `<button data-soi="${soiAct("screen", {screen: "attente", k: "pause"})}"${g && !g.closed && !/answer$/.test(g.step || "") ? ' data-arm="1"' : ""}>⏸️ Pause</button>`}${st.screen === "vote" ? `<button data-soi="${soiAct("screen", {screen: "antenne"})}">✕ Sans vote</button>` : `<button data-soi="c:undo">↩ Annuler</button>`}<button data-soi="c:vol:${({muet: "doux", doux: "normal", normal: "muet"})[st.vol || "doux"]}">${({muet: "🔇 Muet", doux: "🔉 Doux", normal: "🔊 Fort"})[st.vol || "doux"]}</button></div>`;
  }
  const body = {tele: soiRTele, joueurs: soiRJoueurs, mis: soiRMis, reg: soiRReg}[soiAT](a, st, g);
  return `<div class="soi rem" data-g="rem" data-v="${soiAdm ? soiAdm.v : 0}"><div class="top">${top}</div>${soiMsg ? `<p class="card">${esc(soiMsg)}</p>` : ""}${body}<nav class="bar" aria-label="Télécommande">${tabs.map(t => `<button class="${soiAT === t[0] ? "on" : ""}" data-soi="at:${t[0]}"><i>${t[1]}</i>${t[2]}</button>`).join("")}</nav></div>`;
}
const soiFold = {};
const soiFoldBtn = (k, open, close) => `<button class="alt fold" data-soi="fold:${k}" aria-expanded="${!!soiFold[k]}">${soiFold[k] ? close : open}</button>`;
// Ce qui joue en ce moment (pour l'animateur seulement : utile pour accepter une réponse à la main)
const soiSong = (a, g) => { const i = g && /^(blind|demi|paroles)$/.test(g.kind) && (a.items || []).find(x => x.id === g.item), x = i && i.secret; return x ? `${esc(x.title)} · ${esc(x.artist)}${g.kind === "paroles" ? `<br>« ${esc(x.text)} »` : ""}` : ""; };
// La bonne réponse du « Plus proche », pour l'animateur ; les groupes de « Tous pareil » à réunir ou à cacher
const soiSol = (a, g) => { const i = g && g.kind === "proche" && (a.items || []).find(x => x.id === g.item); return i ? `Réponse : ${esc(soiNumF(i.secret.answer, i.payload.year))} ${esc(i.payload.unit || "")}` : ""; };
let soiGm = "";
const soiGroupsBox = (a, g) => { const L = g.groups || [], sel = L.find(x => x.k === soiGm); return `<p>${sel ? `Réunir « ${esc(sel.label)} » avec…` : "Deux réponses pareilles ? Touche « Réunir » sur l'une, puis choisis l'autre."}</p>${L.map(x => `<div class="row"><span><b>${esc(x.label)}</b> · ${x.players.length}${x.hide ? " · caché" : ""}<br><small>${esc(x.players.map(p => soiPl(a, p)).join(", "))}</small></span>${sel ? (x === sel ? `<button class="alt" data-soi="gsel:${esc(x.k)}">Annuler</button>` : `<button data-soi="gto:${esc(x.k)}">Avec</button>`) : `<button class="alt" data-soi="gsel:${esc(x.k)}">Réunir</button><button class="alt" data-soi="${esc("c:hide_group:" + JSON.stringify({k: x.k, on: !x.hide}))}">${x.hide ? "Montrer" : "Cacher"}</button>`}</div>`).join("")}<button class="alt" data-soi="c:regroup">Refaire les groupes tout seul</button>`; };
const soiPl = (a, id) => ((a.players || []).find(p => p.id === id) || {}).label || "?";
// Les réponses reçues : seulement celles qu'on peut encore accepter à la main, puis le reste
function soiRAns(a, g){
  if(g.kind === "pareil") return g.step === "answer" ? `<div class="card"><h2>Réponses de la famille</h2>${soiGroupsBox(a, g)}</div>` : "";
  let todo = 0;
  const L = (a.answers || []).map(r => { const v = r.value || {}, who = `<b>${esc(soiPl(a, r.player))}</b>`;
    if(g.kind === "blind" && r.step === "main"){ if(!v.title || !v.artist) todo++; return `<div class="row"><span>${who} : ${esc(v.text || "")}</span>${[["title", "Titre"], ["artist", "Artiste"]].map(([k, l]) => v[k] ? `<span class="chip">✓ ${l}</span>` : `<button class="alt" data-soi="bok:${g.item}:${k}:${r.player}" aria-label="Accepter : ${l}">${l} ?</button>`).join("")}</div>`; }
    if(g.kind === "demi"){ const got = (a.answers || []).some(x => x.player === r.player && x.correct); if(v.pass) return ""; if(!got) todo++; return `<div class="row"><span>${who} (${SOI_PAL[+r.step.slice(1)] || "?"} s) : ${esc(v.text || "")}</span>${r.correct ? `<span class="chip">✓ Trouvé</span>` : `${v.artist ? `<span class="chip">♪ Artiste</span>` : ""}${got ? "" : `<button class="alt" data-soi="val:${g.item}:${esc(r.step)}:${r.player}">Accepter</button>`}`}</div>`; }
    const t = v.n != null ? soiNumF(v.n) : v.text || (v.member ? (soiPeople().find(p => p.id === +v.member) || {}).name || v.member : "");
    return `<div class="row"><span>${who} : ${esc(t)} ${r.correct ? "✓" : ""}</span></div>`; }).filter(Boolean);
  return L.length ? soiFoldBtn("ans", todo ? `✋ Accepter à la main (${todo})` : `Voir les réponses (${L.length})`, "Cacher les réponses") + (soiFold.ans ? L.join("") : "") : "";
}
function soiRTele(a, st, g){
  if(!(a.items || []).length) return "";
  const ask = !!(g && !g.closed && !/answer$/.test(g.step || "")), wk = st.screen === "attente" ? (st.wait || {}).k : st.screen;
  const tile = (on, to, ic, l, sub, cls) => `<button class="${on ? "on" : ""}${cls || ""}" data-soi="${to}"${ask ? ' data-arm="1"' : ""}${on ? ' aria-current="true"' : ""}><i>${ic}</i><b>${esc(l)}</b>${sub ? `<small>${esc(sub)}</small>` : ""}</button>`;
  let h = "";
  if(g){
    const B = [];
    if(/^(blind|demi|paroles)$/.test(g.kind)) B.push(["🔁 Réécouter", "c:replay"]);
    if(ask || g.kind === "demi" && /^p/.test(g.step || "") && g.closed){ if(g.kind !== "qdlf") B.push([g.kind === "demi" && g.closed ? "▶ Reprendre" : "+ 10 s", soiAct("timer", {secs: 10})]); if(!g.closed) B.push([g.kind === "demi" ? "⏸ Pause" : "✋ Stop", "c:close_game"]); }
    B.push([st.x2 ? "Points ×2 : oui" : "Points ×2 : non", soiAct("x2", {on: !st.x2})]);
    h += `<div class="acts">${B.map(b => `<button class="alt" data-soi="${b[1]}">${b[0]}</button>`).join("")}</div>${soiRAns(a, g)}`;
  }
  if(st.screen === "reveal" && st.reveal && st.reveal.player) h += `<div class="card"><h2>Qui a trouvé la mission de ${esc(soiPl(a, st.reveal.player))} ?</h2><small>${esc(((a.missions || []).find(m => m.player === st.reveal.player) || {}).text || "")}</small>${soiNotes(a, st.reveal.player)}</div>`;
  if(st.screen === "attente" && wk === "pause") h += `<h2>On reprend dans…</h2><div class="acts">${[5, 10, 15, 30].map(m => `<button class="alt" data-soi="${soiAct("screen", {screen: "attente", k: "pause", mins: m})}">${m} min</button>`).join("")}</div>`;
  const curK = g ? g.kind : st.screen === "transition" ? st.next : "";
  h += st.screen === "podium" || st.screen === "wrapped" ? "" : `<div class="card"><p>${st.hide ? "🤫 <b>Classement censuré</b> : personne ne voit les scores, ni à la télé ni sur les téléphones. Toi, tu les as dans Joueurs. Le podium montrera tout." : "👀 Tout le monde voit le classement."}</p><button class="${st.hide ? "alt" : "gold"}" data-soi="${soiAct("hide_board", {on: !st.hide})}"${st.hide ? ' data-arm="1"' : ""}>${st.hide ? "Le montrer de nouveau" : "🤫 Censurer le classement"}</button></div>`;
  h += `<h2>Jeux</h2><div class="rt">${Object.keys(SOI_JX).map(k => { const all = (a.items || []).filter(i => i.game === k).length, n = soiLeft(a, k).length; return !all ? "" : n ? tile(curK === k, soiGoto(k), SOI_JX[k][0], SOI_JX[k][1], n === all ? "" : `reste ${n}`) : `<button disabled><i>${SOI_JX[k][0]}</i><b>${SOI_JX[k][1]}</b><small>terminé</small></button>`; }).join("")}<button class="wide${soiFold.list ? " on" : ""}" data-soi="fold:list" aria-expanded="${!!soiFold.list}"><i>🔎</i><b>${soiFold.list ? "Cacher la liste" : "Choisir dans la liste"}</b></button></div>${soiFold.list ? soiRList(a) : ""}
    <h2>Écrans d'attente</h2><div class="rt">${Object.keys(SOI_WT).map(k => tile(wk === k, /^(repas|antenne|classement)$/.test(k) ? soiAct("screen", {screen: k}) : soiAct("screen", {screen: "attente", k}), SOI_WT[k][0], SOI_WT[k][1], k === "cadeaux" ? "jusqu'à minuit" : "")).join("")}</div>
    <h2>Grands moments</h2><div class="rt">${(a.missions || []).length ? tile(st.screen === "reveal" || curK === "reveal", soiGoto("reveal"), "🕵️", "Révélations") : ""}${tile(st.screen === "podium", soiGoto("podium"), "🏆", "Podium", st.hide ? "montre les scores" : "")}${tile(st.screen === "wrapped", soiGoto("wrapped"), "🎁", "Wrapped")}</div>`;
  return h;
}
let soiLK = "";
function soiRList(a){
  const K = Object.keys(SOI_JX).filter(k => (a.items || []).some(i => i.game === k)); if(!K.includes(soiLK)) soiLK = K[0];
  return `<div class="acts">${K.map(k => `<button class="${k === soiLK ? "gold" : "alt"}" data-soi="lk:${k}">${SOI_JX[k][0]} ${SOI_JX[k][1]}</button>`).join("")}</div>` + (a.items || []).filter(i => i.game === soiLK).map(i => {
    const x = i.secret || {}, title = x.title || x.word || (i.payload && (i.payload.text || i.payload.name)) || "#" + i.ord, sub = /^(blind|demi|paroles)$/.test(soiLK) ? [x.artist, x.year, (x.born || []).length ? "🎂" : ""].filter(Boolean).join(" · ") : "";
    return `<div class="row"><span>${i.done ? "✓ " : ""}${esc(title)}${sub ? `<br><small>${esc(sub)}</small>` : ""}</span>${i.skipped ? `<small>sauté</small>` : `<button data-soi="${soiAct("open", {item: i.id})}" aria-label="Lancer ${esc(title)}">${i.done ? "Refaire" : "▶ Lancer"}</button>${i.done ? "" : `<button class="alt" data-soi="${soiAct("skip_item", {item: i.id})}">Sauter</button>`}`}</div>`; }).join("");
}
let soiPO = 0;   // la fiche ouverte dans « Joueurs »
function soiRJoueurs(a, st, g){
  const P = (a.players || []).slice(), T = ((st.teams || {}).list) || [], ask = g && !g.closed && !/answer$/.test(g.step || "");
  const ans = new Set((a.answers || []).filter(r => !g || r.step === g.step).map(r => r.player)), mis = new Map((a.missions || []).map(m => [m.player, m.done]));
  const teamOf = id => T.findIndex(t => (t.players || []).includes(id));
  P.sort((x, y) => (y.active - x.active) || (y.score - x.score) || x.label.localeCompare(y.label));
  const act = P.filter(p => p.active), off = act.filter(p => !p.online);
  let h = `<h2>${act.length - off.length} sur ${act.length} connectés</h2>${off.length ? `<p>Pas là : <b>${esc(off.map(p => p.label).join(", "))}</b></p>` : ""}<p class="muted">Touche un prénom pour changer ses points ou dire qu'il est absent.</p>`;
  h += P.map(p => { const t = teamOf(p.id), state = !p.active ? "absent" : !p.online ? "hors ligne" : ask ? (ans.has(p.id) ? "✓ a répondu" : "n'a pas répondu") : "connecté";
    return `<button class="alt prow2${p.active ? "" : " gone"}" data-soi="po:${p.id}" aria-expanded="${soiPO === p.id}"><i class="dot ${p.online && p.active ? "on" : ""}"></i><span><b>${esc(p.label)}</b>${t >= 0 ? " " + esc(T[t].emoji) : ""}<br><small>${state}${mis.has(p.id) ? " · mission " + (mis.get(p.id) ? "faite" : "en cours") : ""}</small></span><b class="pt">${p.score}</b></button>` +
      (soiPO === p.id ? `<div class="acts">${[-5, -1, 1, 5].map(d => `<button class="${d > 0 ? "" : "red"}" data-soi="pt:${p.id}:${d}">${d > 0 ? "+" : "−"}${Math.abs(d)}</button>`).join("")}<button class="alt" data-soi="${soiAct("active", {player: p.id, on: !p.active})}">${p.active ? "Est absent" : "Est revenu"}</button></div>` : ""); }).join("");
  h += `<h2>Équipes</h2><p class="muted">Les points d'une équipe = la moyenne de ses joueurs. Chacun garde son score.</p><div class="acts">${[2, 3, 4].map(n => `<button class="alt" data-soi="${soiAct("teams_draw", {n})}">${n} équipes</button>`).join("")}${T.length ? `<button class="red" data-soi="c:teams_off">Retirer</button>` : ""}</div>`;
  if(T.length) h += T.map((t, i) => `<div class="card"><b>${esc(t.emoji)} ${esc(t.name)}</b>${t.score != null ? " · " + t.score + " pts" : ""}<div class="row" style="flex-wrap:wrap">${(t.players || []).map(id => `<span class="chip">${esc(soiPl(a, id))}${T.length > 1 ? ` <button class="alt" data-soi="${soiAct("teams_move", {player: id, team: (i + 1) % T.length})}" aria-label="Passer ${esc(soiPl(a, id))} dans ${esc(T[(i + 1) % T.length].name)}">→ ${esc(T[(i + 1) % T.length].emoji)}</button>` : ""}</span>`).join("")}</div></div>`).join("");
  return h + `<h2>Derniers points</h2>` + soiFoldBtn("pts", "Voir le détail", "Cacher le détail") + (soiFold.pts ? (a.points || []).slice(0, 25).map(q => `<p class="muted">${esc(soiPl(a, q.player))} : ${q.delta > 0 ? "+" : ""}${q.delta} (${esc(q.kind)}${q.note ? " · " + esc(q.note) : ""})</p>`).join("") : "");
}
// Ce que les autres ont écrit sur une personne : l'animateur dit qui a trouvé (+8 pour eux ; si personne, +15 pour elle)
function soiNotes(a, id){
  const L = (a.notes || []).filter(n => n.target === id);
  return L.length ? L.map(n => `<div class="row"><span><b>${esc(soiPl(a, n.guesser))}</b> : ${esc(n.text)}</span><button class="${n.found ? "gold" : "alt"}" aria-pressed="${n.found}" data-soi="jg:${n.guesser}:${n.target}:${n.found ? 0 : 1}">${n.found ? "✓ Trouvé" : "Trouvé ?"}</button></div>`).join("") : `<p class="muted">Personne n'a rien écrit.</p>`;
}
function soiRMis(a, st){
  const M = a.missions || [], n = M.filter(m => m.done).length;
  if(!M.length) return `<h2>Missions</h2><p>Personne n'a encore de mission.</p><button data-soi="assign">Donner une mission à chacun</button>`;
  return `<h2>Missions</h2><p><b>${n} sur ${M.length}</b> accomplies · ${(a.notes || []).length} note${(a.notes || []).length > 1 ? "s" : ""} dans les carnets${a.missions_left != null ? ` · ${a.missions_left} mission${a.missions_left > 1 ? "s" : ""} en réserve` : ""}</p>
    <h2>Carnet d'enquête</h2>${st.carnet_closed ? `<p>Le carnet est fermé : plus personne ne peut écrire.</p>` : `<p>${st.carnet_close_at ? `Il se ferme tout seul à <b>${new Date(st.carnet_close_at).toLocaleTimeString("fr-FR", {hour: "2-digit", minute: "2-digit"})}</b>.` : "Il se ferme tout seul au début des révélations."}</p><div class="acts">${[15, 30, 60].map(m => `<button class="alt" data-soi="${soiAct("carnet_at", {minutes: m})}">Dans ${m} min</button>`).join("")}${st.carnet_close_at ? `<button class="alt" data-soi="${soiAct("carnet_at", {})}">Pas d'heure</button>` : ""}<button class="red" data-soi="c:close_carnet" data-arm="1">Fermer maintenant</button></div>`}
    <h2>Révélations</h2><button data-soi="${soiGoto("reveal")}">🕵️ Les annoncer à la télé</button>
    <h2>Qui a trouvé ?</h2><p class="muted">Lis ce que chacun a écrit et touche « Trouvé ? » quand c'est juste. Tu pourras aussi le faire pendant les révélations.</p>` + soiFoldBtn("jg", "Lire les carnets", "Fermer les carnets") +
    (soiFold.jg ? M.map(m => `<div class="card"><b>${esc(m.label)}</b><br><small>${esc(m.text)}</small>${soiNotes(a, m.player)}</div>`).join("") : "") + `
    <h2>Qui a quoi</h2><p class="muted">Attention : personne ne doit regarder ton écran.</p>` + soiFoldBtn("mis", "Voir les missions", "Cacher les missions") +
    (soiFold.mis ? M.map(m => `<div class="row"><span><b>${esc(m.label)}</b> ${m.done ? "✓" : "○"}<br><small>${esc(m.text)}${m.note ? " · « " + esc(m.note) + " »" : ""}</small></span><button class="alt" data-soi="repl:${m.player}" data-arm="1">Changer</button></div>`).join("") + `<button class="alt" data-soi="assign" data-arm="1">Tout redistribuer au hasard</button>` : "");
}
function soiRReg(a, st){
  const gid = soiGroup(), PL = {off: "Éteinte", soiree: "En cours", wrapped: "Après (Wrapped)"}, empty = !(a.items || []).length;
  if(!soiGroups) soiLoadGroups();
  const best = gid || ((soiGroups || []).find(x => /tuc/i.test(x.name)) || {}).id;   // la famille qui joue, proposée d'avance
  const prep = `<h2>Contenu</h2><select id="soigrp" aria-label="Groupe">${(soiGroups || []).map(x => `<option value="${x.id}" ${x.id === best ? "selected" : ""}>${esc(x.name)}</option>`).join("")}</select><p class="muted">Choisis le groupe qui joue, puis le fichier <b>soiree-24.json</b>.</p><input type="file" id="soifile" accept="application/json,.json">
    ${soiPrep ? `<div class="card"><p>${soiPrep.players} joueurs · ${soiPrep.items} éléments · ${soiPrep.missions} missions</p>${(soiPrep.unknown || []).length ? `<p>Comptes inconnus : ${esc(soiPrep.unknown.join(", "))}</p>` : ""}${(soiPrep.problems || []).map(x => `<p>${esc(x)}</p>`).join("")}<p class="muted">Fichiers audio attendus : ${(soiPrep.files || []).length}</p></div>` : ""}`;
  return (empty ? prep : "") + `<h2>La soirée est</h2><div class="acts two">${Object.keys(PL).map(p => `<button class="${(a.phase || "off") === p ? "gold" : "alt"}" data-soi="ph:${p}">${PL[p]}</button>`).join("")}</div>
    ${(st.program || []).length ? `<h2>Programme</h2>${(st.program || []).map(p => `<div class="row${p.skipped ? " gone" : ""}"><span>${p.done ? "✓ " : ""}<b>${esc(p.title)}</b> ${esc(p.at || "")}${p.x2 ? " · ×2" : ""}${p.skipped ? "<br><small>enlevé</small>" : ""}</span><button class="alt" data-soi="${soiAct("skip_game", {key: p.key, on: !p.skipped})}">${p.skipped ? "Remettre" : "Enlever"}</button></div>`).join("")}` : ""}
    <h2>Cartes du Wrapped</h2><p class="muted">Chacun reçoit sa carte sur son téléphone quand tu les envoies, après la soirée.</p><button class="${st.cards ? "alt" : "gold"}" data-soi="${soiAct("cards", {on: !st.cards})}">${st.cards ? "Retirer les cartes" : "📲 Envoyer les cartes"}</button>
    <h2>Options</h2><div class="acts two"><button class="alt" data-soi="${soiAct("drum", {on: st.drum === false})}">Tambour : ${st.drum === false ? "non" : "oui"}</button><button class="alt" data-soi="${soiAct("preview", {on: !st.preview})}">Essai sans points : ${st.preview ? "oui" : "non"}</button></div>
    <h2>Préparation</h2>${empty ? "" : soiFoldBtn("prep", "Changer le contenu", "Fermer") + (soiFold.prep ? prep : "")}${soiFoldBtn("raz", "Remise à zéro", "Fermer")}${soiFold.raz ? `<p>Efface les points, les réponses et les carnets. Pour les répétitions seulement.</p><button class="red" data-soi="reset">Tout remettre à zéro</button>` : ""}
    <p class="muted">La télé s'ouvre sur l'ordinateur branché dessus : <b>${esc(location.host)}/tv.html</b></p><button class="alt" data-soi="leave">← Revenir au site</button>`;
}
async function soiLoadGroups(){ if(soiLoadGroups.busy) return; soiLoadGroups.busy = 1; try{ const r = await api("noel_admin"); soiGroups = r.groups || []; soiRender(); }catch(e){ soiGroups = []; } }

/* ---------- Actions ---------- */
let soiArm = "";
async function soiClick(e){
  const b = e.target.closest("[data-soi]"); if(!b) return;
  // Bouton à confirmer (on couperait une question, on changerait une mission) : un second toucher dans les 3 secondes
  if(b.dataset.arm && soiArm !== b.dataset.soi){ soiArm = b.dataset.soi; const t = b.querySelector("b") || b, old = t.textContent; t.textContent = "Sûr ? Touche encore"; b.classList.add("arm"); if(navigator.vibrate) navigator.vibrate(15);
    setTimeout(() => { if(soiArm === b.dataset.soi) soiArm = ""; t.textContent = old; b.classList.remove("arm"); soiDraw.last = null; soiRender(); }, 3000); return; }
  soiArm = "";
  const [a, ...p] = b.dataset.soi.split(":");
  const g = soiR && soiR.state && soiR.state.game;
  try{
    if(a === "tab"){ soiTab = p[0]; clearTimeout(soiSee); soiSee = 0; window.scrollTo(0, 0); soiMis = p[0] === "mission" ? null : soiMis; if(p[0] === "carnet") soiCar = null; soiRender(); }
    else if(a === "back"){ location.hash = ""; render(); }
    else if(a === "share") await soiWrapShare();
    else if(a === "leave"){ soiStop(); location.hash = ""; render(); }
    else if(a === "qz"){ const q = soiR && soiR.state && soiR.state.quiz; if(!q || q.closed) return; const old = soiQz[q.key]; soiQz[q.key] = +p[0]; soiRender(); if(navigator.vibrate) navigator.vibrate(15);
      try{ await soiSend("noel_wrapped_vote", {p_key: q.key, p_member: +p[0]}); }catch(er){ soiQz[q.key] = old; soiErr(er); soiRender(); } }
    else if(a === "vote"){ const v = soiR && soiR.state && soiR.state.vote; if(!v || v.closed) return; const old = v.mine; v.mine = p[0]; soiDraw.last = null; soiRender(); if(navigator.vibrate) navigator.vibrate(15);
      try{ await soiSend("noel_soiree_pick", {p_game: p[0]}); }catch(er){ v.mine = old; if(er.code !== "closed") soiErr(er); } soiPollNow(); }
    else if(a === "poll"){ try{ await api("noel_soiree_poll", {p_group: soiGroup(), p_action: p[0]}); }catch(er){ if(er.code === "nothing") toast("Il ne reste qu'un jeu : pas de vote."); else soiErr(er); } soiAT = "tele"; window.scrollTo(0, 0); soiPollNow(); }
    else if(a === "react"){ api("noel_soiree_react", {p_emoji: p[0]}).catch(() => {}); if(navigator.vibrate) navigator.vibrate(15); }
    else if(a === "ans" && g){ const step = p[0], v = {member: +p[1]}; soiSent[g.item + ":" + step] = (soiPeople().find(x => +x.id === +p[1]) || {}).name || true; soiRender();
      try{ await soiSend("noel_soiree_answer", {p_item: g.item, p_step: step, p_value: v}); }catch(er){ if(er.code !== "taken"){ delete soiSent[g.item + ":" + step]; soiErr(er); } soiRender(); } }
    else if(a === "fold"){ soiFold[p[0]] = !soiFold[p[0]]; soiRender(); }
    else if(a === "dpass"){ if(g && g.kind === "demi") await soiDemiSend(g, true); }
    else if(a === "asend"){ if(g && /^(proche|pareil|paroles)$/.test(g.kind)) await soiAskSend(g); }
    else if(a === "gsel"){ soiGm = soiGm === p[0] ? "" : p[0]; soiRender(); }
    else if(a === "gto"){ const from = soiGm; soiGm = ""; await soiCtl("merge", {from, to: p[0]}); soiPollNow(); }
    else if(a === "bok"){ await api("noel_soiree_validate", {p_item: +p[0], p_step: p[1], p_player: +p[2]}); soiPollNow(); }
    else if(a === "pick"){ soiTxt = b.dataset.soi.slice(5); const i = document.getElementById("soitxt"); if(i) i.value = soiTxt; if(g && g.kind === "blind") await soiBlindSend(g, b.classList.contains("tit") ? "title" : b.classList.contains("art") ? "artist" : ""); else if(g && g.kind === "demi") await soiDemiSend(g); }
    else if(a === "ch"){ if(g && g.kind === "pareil"){ soiAk.other = false; soiTxt = b.dataset.soi.slice(3); soiRender(); await soiAskSend(g); } }
    else if(a === "other"){ soiAk.other = true; soiTxt = ""; soiRender(); const i = document.getElementById("soitxt"); if(i) i.focus(); }
    else if(a === "chs"){ soiAk.other = false; soiTxt = g && g.mine && g.mine.text || ""; soiRender(); }
    else if(a === "pad"){ if(g && g.kind === "proche" && !g.closed){ const k = p[0], c = soiTxt.replace(/\s/g, ""); soiTxt = k === "del" ? c.slice(0, -1) : c.length >= (g.payload.year ? 4 : 12) || (k === "," && /[.,]/.test(c)) ? c : k === "," ? (c || "0") + "," : (c === "0" ? "" : c) + k;
      const i = document.getElementById("soitxt"), z = document.querySelector(".soi [data-z]"); if(i) i.value = soiTxt; if(z) z.innerHTML = soiAskZone(g); } }
    else if(a === "send" && g){ const step = p[0], t = (document.getElementById("soitxt") || {}).value || soiTxt; if(!t.trim()) return; soiSent[g.item + ":" + step] = true; soiTxt = "";
      try{ await soiSend("noel_soiree_answer", {p_item: g.item, p_step: step, p_value: {text: t.trim()}}); }catch(er){ if(er.code !== "taken") soiErr(er); } soiRender(); }
    else if(a === "see"){ clearTimeout(soiSee); soiSee = soiSee ? 0 : setTimeout(() => { soiSee = 0; soiRender(); }, 12000); soiRender(); }
    else if(a === "done"){ await soiSend("noel_soiree_mission_done", {p_done: true, p_note: (document.getElementById("soinote") || {}).value || ""}); soiMis = null; soiRender(); }
    else if(a === "swap"){ b.disabled = true; try{ soiMis = await soiSend("noel_soiree_mission_change", {p_left: +p[0]}); clearTimeout(soiSee); soiSee = setTimeout(() => { soiSee = 0; soiRender(); }, 12000); toast("Voici ta nouvelle mission."); }
      catch(er){ if(er.code === "nothing") toast("Il n'y a plus d'autre mission en réserve."); else soiErr(er); if(!er.net) soiMis = null; } soiDraw.last = null; window.scrollTo(0, 0); soiRender(); }
    else if(a === "undone"){ await soiSend("noel_soiree_mission_done", {p_done: false, p_note: ""}); soiMis = null; soiRender(); }
    else if(a === "jg"){ await api("noel_soiree_judge", {p_guesser: +p[0], p_target: +p[1], p_found: p[2] === "1"}); soiPollNow(); }
    else if(a === "at"){ soiAT = p[0]; soiMsg = ""; soiDraw.last = ""; window.scrollTo(0, 0); soiRender(); }
    else if(a === "lk"){ soiLK = p[0]; soiRender(); }
    else if(a === "po"){ soiPO = soiPO === +p[0] ? 0 : +p[0]; soiRender(); }
    else if(a === "c"){ const act = p[0], raw = b.dataset.soi.split(":").slice(2).join(":"), args = !raw ? {} : raw[0] === "{" ? JSON.parse(raw) : {[act]: raw}; soiMsg = "";
      b.classList.add("go"); const r = await soiCtl(act, args); b.classList.remove("go");
      if(r && r.error && r.error !== "closed") toast(r.error === "nothing" ? "Rien à annuler." : (MSG[r.error] || r.error));
      else if(act === "undo" && r) toast("Annulé : " + ({next: "le dernier geste", open: "le lancement", screen: "le changement d'écran", reveal_next: "la révélation", reveal_begin: "le début des révélations", skip_item: "le saut", skip_game: "le programme", done_game: "le programme", close_game: "le stop", reveal_song: "la révélation de la chanson"}[r.undone] || "le dernier geste") + ".");
      if(/^(open|screen|next|reveal_begin|reveal_next|undo)$/.test(act) && soiAT === "tele"){ soiFold.ans = soiFold.list = false; window.scrollTo(0, 0); }
      soiPollNow(); }
    else if(a === "val"){ await api("noel_soiree_validate", {p_item: +p[0], p_step: p[1], p_player: +p[2]}); soiPollNow(); }
    else if(a === "pt"){ await api("noel_soiree_points_fix", {p_player: +p[0], p_delta: +p[1], p_note: "télécommande"}); soiPollNow(); }
    else if(a === "assign"){ const r = await api("noel_soiree_assign_missions", {p_mode: "hasard"}); soiMsg = r.assigned + " missions attribuées"; soiPollNow(); }
    else if(a === "repl"){ await api("noel_soiree_replace_mission", {p_player: +p[0]}); soiMsg = "Mission remplacée"; soiPollNow(); }
    else if(a === "ph"){ if(!confirm({off: "Éteindre la soirée ? Les téléphones ne la verront plus.", soiree: "Remplacer le site par la soirée chez les joueurs ? Les autres ne voient rien.", wrapped: "Passer à l'après-soirée ? Les jeux se ferment."}[p[0]])) return; await api("noel_soiree_phase", {p_group: soiGroup(), p_phase: p[0]}); soiMsg = ""; soiPollNow(); }
    else if(a === "reset"){ if(!confirm("Remettre la soirée à zéro ?") || !confirm("Vraiment tout effacer (points, réponses, carnets) ?")) return; const r = await api("noel_soiree_reset", {p_group: soiGroup(), p_force: true}); soiMsg = "Remise à zéro faite"; soiPollNow(); }
  }catch(er){ soiErr(er); }
}
function soiPollNow(){ soiV = null; clearTimeout(soiLoop); soiPoll(); }
function soiInput(e){ if(e.target.dataset.soin) return soiNtIn(e.target); if(e.target.id === "soitxt"){ soiTxt = e.target.value; soiSug(); const g = soiR && soiR.state && soiR.state.game, z = document.querySelector(".soi [data-z]"); if(z && g && g.step === "main" && /^(proche|pareil|paroles)$/.test(g.kind)) z.innerHTML = g.kind === "paroles" ? soiParZone(g) : soiAskZone(g); } }
function soiSay(t){ soiDraw.last = null; document.querySelectorAll(".soi .bmsg").forEach(p => { if(t) p.textContent = t; }); }   // « J'envoie… » tout de suite, sans attendre la réponse
function soiSug(){ const box = document.querySelector(".soi .sug"); if(!box) return; let h = soiSugHtml(); if(!h){ const m = document.querySelector(".soi [data-z] .bmsg"); if(m && m.textContent) h = `<p class="bmsg">${m.innerHTML}</p>`; }   // clavier ouvert : le résultat du dernier essai se lit sous le champ
  if(box.innerHTML !== h) box.innerHTML = h; }
document.addEventListener("change", async e => {
  if(e.target.id === "soigrp"){ soiAdm = soiAdm || {}; soiAdm.group = +e.target.value; }
  if(e.target.id !== "soifile" || !e.target.files[0]) return;
  try{ const c = JSON.parse(await e.target.files[0].text());
    if(c && Array.isArray(c.missions) && !c.players){ const r = await api("noel_soiree_missions_add", {p_group: soiGroup() || +(document.getElementById("soigrp") || {}).value, p_missions: c.missions}); soiMsg = r.added ? `${r.added} mission${r.added > 1 ? "s ajoutées" : " ajoutée"}, rien d'autre n'a changé.` : "Ces missions étaient déjà là."; soiPollNow(); return; }
    const r = await api("noel_soiree_setup", {p_group: soiGroup() || +(document.getElementById("soigrp") || {}).value, p_content: c}); soiPrep = r; soiMsg = `C'est prêt : ${r.players} joueurs, ${r.items} questions et morceaux.`;
    if(r.missions) try{ await api("noel_soiree_assign_missions", {p_mode: "hasard"}); soiMsg += " Chacun a sa mission."; }catch(er){}
    soiPollNow(); }catch(er){ soiErr(er); }
});

/* ---------- Compte à rebours, après-peinture ---------- */
function soiTick(){
  { const g = soiR && soiR.state && soiR.state.game;   // temps presque écoulé : ce qui est écrit part tout seul
    if(g && g.step === "main" && !g.closed && g.deadline_at && soiAk.item === g.item && soiAk.auto !== g.deadline_at && document.getElementById("soitxt") && Date.parse(g.deadline_at) - soiNow() < 700){ soiAk.auto = g.deadline_at; soiAskSend(g, true); } }
  document.querySelectorAll("[data-soicd]").forEach(el => { const s = Math.max(0, Math.ceil((Date.parse(el.dataset.soicd) - soiNow()) / 1000)); el.textContent = s + " s"; });
  document.querySelectorAll("[data-soims]").forEach(el => { const s = Math.max(0, Math.ceil((Date.parse(el.dataset.soims) - soiNow()) / 1000)); el.textContent = Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0"); });
  if(soiLoop && !document.hidden && Date.now() - soiAt > 10000) soiPoll();   // chien de garde : la lecture ne s'arrête jamais
  soiAwake();
}
// L'écran ne s'éteint pas pendant une question (si le téléphone sait le faire)
let soiWk = null, soiWkAsk = false;
function soiAwake(){
  if(!navigator.wakeLock) return;
  const on = !document.hidden && (!!document.querySelector(".soi.rem") || soiAsking(soiR && soiR.state && soiR.state.screen === "game" && soiR.state.game));   // la télécommande reste allumée toute la soirée
  if(on && !soiWk && !soiWkAsk){ soiWkAsk = true; navigator.wakeLock.request("screen").then(w => { soiWk = w; w.addEventListener("release", () => { soiWk = null; }); }).catch(() => {}).then(() => setTimeout(() => { soiWkAsk = false; }, 5000)); }
  else if(!on && soiWk){ soiWk.release().catch(() => {}); soiWk = null; }
}
function soiAfterPaint(){ soiTick(); }
