const mark = `<svg viewBox="0 0 38 38" aria-hidden="true" width="36" height="36"><path d="M6 29A16 16 0 1 1 13 34L3 36Z" fill="none" stroke="currentColor" stroke-width="3.2" stroke-linejoin="round"/><path d="M15 10h6a4.6 4.6 0 0 1 0 9h-6m0 0h7a4.6 4.6 0 0 1 0 9h-7V10" stroke="currentColor" stroke-width="3" fill="none" stroke-linejoin="round"/></svg>`;
const devices = `<svg viewBox="0 0 150 96" aria-hidden="true" width="138" height="90" stroke="#2A211C" stroke-width="1.65" stroke-linejoin="round" stroke-linecap="round">
<path d="M17 78V26q0-7 7-7h99q7 0 7 7v52" fill="#F1E7DB"/><path d="M6 78h136q-2 9-11 9H17Q8 87 6 78" fill="#FBF6EF"/><path d="M58 78v3h31v-3" fill="#E0694F"/>
<rect x="32" y="8" width="94" height="60" rx="8" fill="#FBF6EF"/><path d="M60 8v60" /><path d="M32 17q0-9 9-9h19v60H40q-8 0-8-8z" fill="#C8553D"/><path d="M39 19l4-4m-4 0 4 4m-4 13h14m-14 8h14m-14 8h10"/>
<path d="M76 32q0-7 7-7h20q7 0 7 7v10q0 7-7 7H89l-10 7v-8q-3-2-3-6z" fill="#C8553D"/><path d="M84 34h18m-18 7h12"/>
<rect x="112" y="43" width="30" height="46" rx="5" fill="white"/><path d="M122 48h10m-12 17 5 5 10-12" fill="none" stroke-width="2.5"/></svg>`;
const searchIcon=`<svg width="21" height="21" viewBox="0 0 24 24" stroke="currentColor" fill="none" stroke-width="1.8"><circle cx="10.5" cy="10.5" r="6.8"/><path d="m16 16 5 5"/></svg>`;

export function shell(nonce:string, online:boolean){
return `<style nonce="${nonce}">
@font-face{font-family:BaatlyDevanagari;src:url('/web/devanagari.woff2') format('woff2');font-display:swap;unicode-range:U+0900-097F,U+A8E0-A8FF,U+1CD0-1CFF}
*{box-sizing:border-box}body{margin:0;font:16px/1.45 BaatlyDevanagari,"Segoe UI",Arial,sans-serif;color:#2A211C;background:#FBF6EF}
button,input{font:inherit;color:inherit;border:none;background:transparent}button{cursor:pointer}button:disabled{opacity:.56;cursor:wait}
button:focus-visible,input:focus-visible{outline:2px solid #A73E28;outline-offset:3px}
[hidden],body:has(#room:not([hidden])) :is(.banner,footer),body:has(#room[hidden]) #end,.mobilePair :is(.banner,footer,#remember,#refreshQR){display:none!important}
header{display:flex;align-items:center;gap:14px;height:64px;padding:0 3vw}
header strong{display:inline-flex;gap:7px;align-items:center;color:#C8553D;letter-spacing:-.7px;font-size:23px;font-weight:750}
header span{flex:1;color:#68564A;font-size:14px}
body:has(#room[hidden]) header span{visibility:hidden}
main{width:min(878px,93vw);margin:clamp(12px,3vh,54px) auto 22px}
.banner,#link,dialog{background:white;border:1px solid #2A211C;border-radius:26px}
.banner{display:flex;align-items:center;padding:20px 44px;gap:24px;margin-bottom:16px;min-height:138px}
.banner svg{flex:none}.banner div{flex:1;line-height:1.35}.banner b{display:block;font-size:18px;margin-bottom:5px;font-weight:600}
.primary,#status button,#retry{display:inline-flex;align-items:center;justify-content:center;gap:18px;background:#C8553D;color:white;border:1px solid #C8553D;border-radius:50px;padding:13px 26px;font-weight:500;transition:background .15s}
.primary:hover,#status button:hover,#retry:hover{background:#A73E28}
#link{padding:46px 48px;display:grid;grid-template-columns:minmax(0,1fr) 238px;gap:32px;min-height:402px}
h1,h2{font-weight:400;letter-spacing:-.6px;line-height:1.2;margin:0 0 32px;font-size:32px}
ol{list-style:none;counter-reset:step;padding:0;margin:0 0 15px;display:grid;gap:19px}
li{counter-increment:step;position:relative;display:flex;gap:12px;align-items:center;min-height:27px}
li:before{content:counter(step);border:1px solid #2A211C;border-radius:50%;height:24px;width:24px;text-align:center;font-size:13px;line-height:24px;flex:none;background:white}
li:not(:last-child):after{content:"";position:absolute;left:12px;width:1px;height:20px;top:calc(50% + 13px);background:#2A211C}
.link{padding:0 0 1px;border-bottom:2px solid #C8553D;font-weight:500}
.link:hover{color:#A73E28}.steps,.qr{display:flex;flex-direction:column;align-items:flex-start}
#remember{margin-top:auto;padding-top:29px;display:flex;align-items:center;gap:12px;cursor:pointer;font-weight:500;font-size:15px}
#remember input{width:19px;height:19px;accent-color:#C8553D;margin:0}
.qr{align-items:center;justify-content:space-between;gap:8px}
canvas{display:block;width:calc(100% + 26px);max-width:275px;image-rendering:pixelated;margin:-13px 0 -12px}
#status{font-size:13px;color:#68564A;text-align:center}#refreshQR{margin-top:6px;font-size:15px}
footer{text-align:center;padding:25px 0 10px}dialog{padding:32px;width:min(450px,90vw);color:inherit}
dialog::backdrop{background:#2A211C55}dialog h2{font-size:24px;margin-bottom:16px}dialog p{white-space:pre-line;margin-bottom:24px}
.mobilePair main{max-width:480px;margin:6vh auto}.mobilePair #link{display:block;text-align:center;min-height:0;padding:34px 24px}
.mobilePair .steps{align-items:center}.mobilePair h1{font-size:28px;margin:20px 0 16px}
.mobilePair .qr{margin-top:24px}#status button{font-size:16px;color:white}
body:has(#room:not([hidden])){background:#FBF6EF;overflow:hidden}
body:has(#room:not([hidden])) main{width:100%;margin:0}
body:has(#room:not([hidden])) header{height:54px;background:#fff;border-bottom:1px solid #EDE3D7;padding:0 22px}
#end{border:1px solid #EDE3D7;border-radius:22px;padding:6px 16px;font-size:14px}
#room{margin:auto;display:grid;grid-template-columns:clamp(310px,31vw,450px) minmax(0,1fr);background:#fff;height:calc(100dvh - 54px)}
aside,article{display:flex;flex-direction:column;min-height:0;min-width:0}
aside{border-right:1px solid #EDE3D7;padding-top:17px}
aside h2{margin:0 20px 16px;font-size:24px;font-weight:650}
.searchbar{display:flex;align-items:center;gap:10px;margin:0 16px;border-radius:28px;background:#F1E7DB;color:#68564A;padding:0 15px}
.searchbar input{height:42px;min-width:0;flex:1;outline:none;color:#2A211C}
.searchbar:focus-within{box-shadow:0 0 0 2px #C8553D}
#filters{display:flex;gap:6px;padding:12px 15px;flex-wrap:wrap}
#filters button{border-radius:20px;border:1px solid #EDE3D7;padding:5px 11px;font-size:13px}
#filters .on{color:white;border-color:#C8553D;background:#C8553D}
#list,#log{overflow-y:auto;flex:1;scrollbar-width:thin}
#list{padding:0 9px 12px}
#list button{width:100%;display:flex;align-items:center;text-align:left;gap:13px;border-radius:13px;padding:12px}
#list .selected,#list button:hover,#end:hover,.icon:hover{background:#F1E7DB}
.avatar{flex:none;color:#A73E28;border-radius:50%;width:47px;height:47px;display:grid;place-items:center;font-size:18px;background:#F1E7DB;font-weight:600}
.rowtext{display:grid;flex:1;min-width:0;grid-template-columns:minmax(0,1fr) auto;gap:4px 8px;align-items:center}
.rowtext b,.rowtext small,#title{text-overflow:ellipsis;overflow:hidden;white-space:nowrap}
.rowtext b{font-weight:550;font-size:16px}.rowtext small{font-size:14px;color:#68564A}
.rowtext time{font-size:12px;color:#68564A}.rowtext i{height:11px;width:11px;background:#C8553D;border-radius:50%;justify-self:end}
article{background-color:#FBF6EF;position:relative}
nav,form{display:flex;align-items:center;gap:12px;background:white;padding:10px 18px}
nav{min-height:68px;border-bottom:1px solid #EDE3D7}
#title{font-weight:550;flex:1}.icon{display:grid;place-items:center;flex:none;width:38px;height:38px;border-radius:50%;font-size:22px}
#back{display:none}#find{padding:10px 22px;background:white;border-top:1px solid #EDE3D7}
#log{padding:22px clamp(18px,6vw,96px);background-image:radial-gradient(#8A7B7030 .9px,transparent .9px);background-size:18px 18px}
#log p{margin:5px 0;white-space:pre-wrap;overflow-wrap:anywhere;width:fit-content;max-width:80%;background:white;padding:7px 11px;border-radius:3px 12px 12px 12px;box-shadow:0 1px 1px #0002;font-size:15px}
#log .mine small{color:white}#log .mine{margin-left:auto;background:#C8553D;color:white;border-radius:12px 3px 12px 12px}
#log small{float:right;font-size:11px;color:#68564A;margin:7px 0 0 14px}
#log p:after{content:"";display:block;clear:both}
.day{margin:12px auto;background:#fff;padding:5px 12px;width:fit-content;border-radius:9px;color:#68564A;font-size:12px}
#empty{margin:auto;text-align:center;padding:22px;color:#68564A}
#empty svg{width:190px;height:130px}#empty h2{margin:20px 0 9px;font-size:29px}
#room:not(.open) :is(nav,#log,form),.open #empty{display:none}
form{margin:10px 16px 14px;border-radius:32px;box-shadow:0 1px 4px #0001;padding:7px 9px 7px 12px;gap:6px}
form input{min-width:0;flex:1;padding:8px;outline:none!important}
#send{background:#C8553D;color:#FFFFFF}#emoji{margin:0 16px;padding:10px 14px;background:white;border-radius:20px}
#emoji button{font-size:22px;padding:4px}
@media(max-width:760px){
header{height:55px}header strong{font-size:19px}header strong svg{width:30px}main{margin-top:6px}
.banner{padding:14px;gap:10px;min-height:0;margin-bottom:12px}.banner svg{width:64px;height:50px}
.banner b{font-size:15px;margin:0}.banner div{font-size:0}.banner button{font-size:14px;padding:9px 13px}
#link{display:flex;flex-direction:column;padding:24px 20px;gap:22px}
h1{font-size:26px;margin-bottom:16px}ol{gap:12px;font-size:14px}li:not(:last-child):after{height:13px}
#remember{padding-top:20px;font-size:14px}.qr{margin:auto;width:100%}canvas{width:220px}
footer{font-size:14px}#room{display:flex}aside,article{width:100%}
#room:not(.open) article,.open aside{display:none}#back:not([hidden]){display:grid}
body:has(#room:not([hidden])) header{padding:0 12px;gap:7px}header span{font-size:11px}
#end{padding:5px 10px}form{margin:8px}nav{padding:8px;gap:7px}#log p{max-width:92%}
}
</style>
<header><strong>${mark}BAATLY</strong><span>Web</span><button id="end">Log out</button></header>
<main>
<section class="banner">${devices}<div><b>BAATLY for Android</b>Link the online test app to your computer, or try a test chat with your phone camera.</div><button id="appSteps" class="primary">App guide ↗</button></section>
<section id="link"><div class="steps"><h1>Scan to log in</h1>
<ol>${online?'<li>Scan the QR code with your phone camera.</li><li>Open the link and tap Approve login.</li><li>Open My phone on your computer to chat.</li>':'<li>Open BAATLY on your phone.</li><li>Go to Chats → ⋮ → BAATLY Web.</li><li>Scan this code and approve the link.</li>'}</ol>
<button class="link" id="help">Need help? ↗</button>
<label id="remember"><input type="checkbox" id="keep" checked>Stay logged in on this browser</label></div>
<div class="qr"><canvas id="code" aria-label="BAATLY login QR code"></canvas><div id="status" role="status">Connecting…</div><button id="retry" hidden>Try again</button><button class="link" id="refreshQR">Get a new QR code ↻</button></div></section>
<footer>First time on BAATLY? <button id="intro" class="link">Get started ↗</button></footer>
<section id="room" hidden><aside><h2>Chats</h2><label class="searchbar">${searchIcon}<input id="search" placeholder="Search chats" aria-label="Search chats"></label>
<div id="filters"><button class="on">All</button><button>Unread</button><button>Groups</button><button>Archived</button></div><div id="list"></div></aside>
<article><div id="empty">${devices}<h2>BAATLY Web</h2>Choose a chat to start messaging.</div>
<nav><button id="back" class="icon" aria-label="Back">←</button><div class="avatar" id="face"></div><b id="title">Choose a chat</b><button class="icon" id="findButton" aria-label="Search messages">${searchIcon}</button></nav>
<input hidden id="find" type="search" placeholder="Search this conversation" aria-label="Search messages">
<div id="log" aria-live="polite"></div><div id="emoji" hidden></div>
<form hidden><button id="smile" class="icon" type="button" aria-label="Emoji">☺</button><input autocomplete="off" placeholder="Type a message" aria-label="Message" maxlength="2000" required><button id="send" class="icon" aria-label="Send"><svg width="22" height="22" viewBox="0 0 24 24" fill="currentColor"><path d="M3 3 23 12 3 21 4 13 16 12 4 11Z"/></svg></button></form></article></section>
<dialog id="guide"><h2></h2><p></p><button class="primary">Got it</button></dialog></main>`;
}
